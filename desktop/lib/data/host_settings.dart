import 'dart:convert';
import 'dart:io';

class HostSettings {
  const HostSettings(this.uri, {required this.allowLoopbackHttp});

  final Uri uri;
  final bool allowLoopbackHttp;
  static const defaultProduction = 'https://server200:8788';

  factory HostSettings.read({File? configFile}) {
    const compileTimeHost = String.fromEnvironment('HRPRO_HOST');
    const development = bool.fromEnvironment('HRPRO_DEV_LOOPBACK');
    if (compileTimeHost.isNotEmpty) {
      return HostSettings(
        Uri.parse(compileTimeHost),
        allowLoopbackHttp: development,
      );
    }
    final folder = File(Platform.resolvedExecutable).parent.path;
    final file =
        configFile ?? File('$folder${Platform.pathSeparator}host_config.json');
    if (!file.existsSync()) {
      return HostSettings(
        Uri.parse(defaultProduction),
        allowLoopbackHttp: false,
      );
    }
    if (file.lengthSync() > 4096) {
      throw const FormatException('Host configuration is too large');
    }
    final json = jsonDecode(file.readAsStringSync());
    if (json is! Map || json['host'] is! String) {
      throw const FormatException('Host configuration must specify a URL');
    }
    final uri = Uri.parse(json['host'] as String);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const FormatException(
        'Host configuration requires an HTTPS origin',
      );
    }
    return HostSettings(uri, allowLoopbackHttp: false);
  }
}
