/// A currently available remainder of a positive leave-balance lot.
///
/// Amounts are decimal strings because PostgreSQL `numeric` values must not be
/// routed through binary floating point. Dates use the ISO `yyyy-MM-dd` form.
final class LeaveLotBalance {
  const LeaveLotBalance({
    required this.lotId,
    required this.available,
    required this.unit,
    required this.effectiveOn,
    required this.expiresOn,
    required this.sourceEventType,
  });

  final String lotId;
  final String available;
  final String unit;
  final String effectiveOn;
  final String? expiresOn;
  final String sourceEventType;
}

/// A positive amount to take from one lot.
final class LeaveLotAllocationEntry {
  const LeaveLotAllocationEntry({required this.lotId, required this.amount});

  final String lotId;
  final String amount;
}

/// Invalid, conflicting, or insufficient input to leave-lot allocation.
final class LeaveLotAllocationException implements Exception {
  const LeaveLotAllocationException(this.message);

  final String message;

  @override
  String toString() => 'LeaveLotAllocationException: $message';
}

/// Allocates a requested reduction from eligible lots in the established FIFO
/// order: effective date first, then lot id. Expiry is exclusive for
/// eligibility (`expiresOn == asOf` is expired), but does not reorder lots.
///
/// This class is pure: it has no database or clock dependency. Callers provide
/// the as-of date and the current available remainder for each lot.
final class LeaveLotAllocation {
  LeaveLotAllocation._();

  static const int _scale = 1000000;
  static final RegExp _amountPattern = RegExp(r'^[0-9]+(?:\.[0-9]{1,6})?$');
  static final RegExp _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static const Set<String> _lotSources = {
    'opening_balance',
    'accrual',
    'adjustment',
  };

  /// Returns FIFO allocations whose amounts sum exactly to [amount].
  ///
  /// Lot remainders and [amount] are parsed as non-negative decimal values
  /// with up to six fractional digits and represented internally as integer
  /// millionths. Duplicate lot ids, malformed or contradictory metadata,
  /// invalid/non-positive requests, and requests larger than the eligible
  /// remainder all fail closed with [LeaveLotAllocationException].
  static List<LeaveLotAllocationEntry> allocate({
    required Iterable<LeaveLotBalance> lots,
    required String amount,
    required String asOf,
    bool accrualOnly = false,
  }) {
    final asOfDate = _dateKey(asOf, 'asOf');
    final requested = _parseUnits(amount, 'amount');
    if (requested == BigInt.zero) {
      throw const LeaveLotAllocationException('amount must be positive');
    }

    final seenIds = <String>{};
    final validatedLots = <_ValidatedLot>[];
    String? unit;
    for (final lot in lots) {
      if (lot.lotId.trim().isEmpty || !seenIds.add(lot.lotId)) {
        throw const LeaveLotAllocationException('lot ids must be non-empty and unique');
      }
      if (lot.unit != 'days' && lot.unit != 'hours') {
        throw const LeaveLotAllocationException('lot unit is invalid');
      }
      if (unit != null && unit != lot.unit) {
        throw const LeaveLotAllocationException('lot units are inconsistent');
      }
      unit = lot.unit;
      if (!_lotSources.contains(lot.sourceEventType)) {
        throw const LeaveLotAllocationException('lot source event type is invalid');
      }

      final effectiveOn = _dateKey(lot.effectiveOn, 'effectiveOn');
      final expiresOn = lot.expiresOn == null
          ? null
          : _dateKey(lot.expiresOn!, 'expiresOn');
      if (expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0) {
        throw const LeaveLotAllocationException('lot expiry must follow its effective date');
      }
      final available = _parseUnits(lot.available, 'available');
      final eligible = effectiveOn.compareTo(asOfDate) <= 0 &&
          (expiresOn == null || expiresOn.compareTo(asOfDate) > 0) &&
          (!accrualOnly || lot.sourceEventType == 'accrual');
      if (eligible && available > BigInt.zero) {
        validatedLots.add(_ValidatedLot(
          lotId: lot.lotId,
          effectiveOn: effectiveOn,
          available: available,
        ));
      }
    }

    validatedLots.sort((left, right) {
      final dateOrder = left.effectiveOn.compareTo(right.effectiveOn);
      return dateOrder == 0 ? left.lotId.compareTo(right.lotId) : dateOrder;
    });

    var remaining = requested;
    final result = <LeaveLotAllocationEntry>[];
    for (final lot in validatedLots) {
      if (remaining == BigInt.zero) break;
      final take = remaining < lot.available ? remaining : lot.available;
      result.add(LeaveLotAllocationEntry(
        lotId: lot.lotId,
        amount: _formatUnits(take),
      ));
      remaining -= take;
    }
    if (remaining > BigInt.zero) {
      throw const LeaveLotAllocationException('requested amount exceeds eligible lot balance');
    }
    return List<LeaveLotAllocationEntry>.unmodifiable(result);
  }

  static BigInt _parseUnits(String value, String field) {
    if (!_amountPattern.hasMatch(value)) {
      throw LeaveLotAllocationException('$field must be a plain decimal with at most 6 places');
    }
    final pieces = value.split('.');
    final whole = BigInt.parse(pieces.first) * BigInt.from(_scale);
    final fraction = pieces.length == 1
        ? BigInt.zero
        : BigInt.parse(pieces[1].padRight(6, '0'));
    return whole + fraction;
  }

  static String _dateKey(String value, String field) {
    if (!_datePattern.hasMatch(value)) {
      throw LeaveLotAllocationException('$field must be an ISO yyyy-MM-dd date');
    }
    final parts = value.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final day = int.parse(parts[2]);
    if (year < 1) {
      throw LeaveLotAllocationException('$field is not a valid calendar date');
    }
    if (month < 1 || month > 12) {
      throw LeaveLotAllocationException('$field is not a valid calendar date');
    }
    final isLeapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    final daysInMonth = switch (month) {
      2 => isLeapYear ? 29 : 28,
      4 || 6 || 9 || 11 => 30,
      _ => 31,
    };
    if (day < 1 || day > daysInMonth) {
      throw LeaveLotAllocationException('$field is not a valid calendar date');
    }
    return value;
  }

  static String _formatUnits(BigInt value) {
    final whole = value ~/ BigInt.from(_scale);
    final remainder = value.remainder(BigInt.from(_scale));
    if (remainder == BigInt.zero) return whole.toString();
    final fraction = remainder.toString().padLeft(6, '0').replaceFirst(
      RegExp(r'0+$'),
      '',
    );
    return '$whole.$fraction';
  }
}

final class _ValidatedLot {
  const _ValidatedLot({
    required this.lotId,
    required this.effectiveOn,
    required this.available,
  });

  final String lotId;
  final String effectiveOn;
  final BigInt available;
}
