import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

String companyError(AppLocalizations s, Object error) => switch (error) {
  HostError(reason: ApiFailure.conflict) => s.companyConflict,
  HostError(reason: ApiFailure.forbidden) => s.accessDenied,
  HostError(reason: ApiFailure.unauthorized) => s.sessionExpired,
  _ => s.serverUnavailable,
};

Map<String, String> _labels(AppLocalizations s) => {
  'code': s.companyCode,
  'name_ar': s.nameArabic,
  'name_en': s.nameEnglish,
  'name_fr': s.nameFrench,
  'tax_number': s.taxNumber,
  'registration_number': s.registrationNumber,
  'nssf_number': s.nssfNumber,
  'address': s.companyAddress,
  'phone': s.companyPhone,
  'currency': s.companyCurrency,
};

class CompanyProfile extends ConsumerStatefulWidget {
  const CompanyProfile({super.key, this.company, this.readOnly = false});
  final Company? company;
  final bool readOnly;
  @override
  ConsumerState<CompanyProfile> createState() => _CompanyProfileState();
}

class _CompanyProfileState extends ConsumerState<CompanyProfile> {
  final form = GlobalKey<FormState>();
  final controllers = <String, TextEditingController>{};
  bool busy = false;
  String? operation;
  String? previousPayload;
  Object? problem;

  bool get _readOnly =>
      widget.readOnly ||
      (widget.company != null && !widget.company!.canManage);

  @override
  void initState() {
    super.initState();
    final company = widget.company;
    final values = {
      'code': company?.code ?? '',
      for (final lang in ['ar', 'en', 'fr'])
        'name_$lang': company?.names[lang] ?? '',
      for (final key in Company.profileKeys)
        key: company?.profile[key] ?? (key == 'currency' ? 'LBP' : ''),
    };
    for (final e in values.entries) {
      controllers[e.key] = TextEditingController(text: e.value);
    }
  }

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy || _readOnly || !form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => problem = const HostError(ApiFailure.unauthorized));
      return;
    }
    final values = {
      for (final e in controllers.entries) e.key: e.value.text.trim(),
    };
    for (final key in ['code', 'currency']) {
      values[key] = values[key]!.toUpperCase();
    }
    final payload = jsonEncode(values);
    if (previousPayload != payload) {
      operation = newOperationId();
      previousPayload = payload;
    }
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await ref
          .read(hostProvider)
          .writeCompany(token, operation!, values, company: widget.company);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => problem = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final labels = _labels(s);
    final readOnly = _readOnly;
    String? validate(String key, String? value) {
      final entered = (value ?? '').trim();
      if (key.startsWith('name_') && entered.isEmpty) return s.requiredField;
      if (key == 'code' &&
          !RegExp(r'^[A-Z0-9_-]{2,20}$').hasMatch(entered.toUpperCase())) {
        return s.invalidBranchCode;
      }
      if (key == 'currency' &&
          !RegExp(r'^[A-Z]{3}$').hasMatch(entered.toUpperCase())) {
        return s.invalidCurrency;
      }
      return null;
    }

    return AlertDialog(
      scrollable: true,
      title: Text(
        readOnly
            ? s.companyProfile
            : widget.company == null
            ? s.addCompany
            : s.editCompany,
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in labels.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    key: ValueKey('company-field-${entry.key}'),
                    controller: controllers[entry.key],
                    readOnly: readOnly,
                    enabled: !busy,
                    maxLength: entry.key == 'code'
                        ? 20
                        : entry.key == 'currency'
                        ? 3
                        : entry.key == 'address'
                        ? 320
                        : entry.key.startsWith('name_')
                        ? 160
                        : 80,
                    textDirection: entry.key == 'name_ar'
                        ? TextDirection.rtl
                        : entry.key == 'address'
                        ? null
                        : TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: entry.value,
                      counterText: '',
                    ),
                    validator: (v) => validate(entry.key, v),
                  ),
                ),
              if (problem case final Object error)
                Text(
                  companyError(s, error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(readOnly ? s.close : s.cancel),
        ),
        if (!readOnly)
          FilledButton(onPressed: busy ? null : save, child: Text(s.save)),
      ],
    );
  }
}
