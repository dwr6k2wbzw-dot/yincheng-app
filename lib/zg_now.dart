const _zg = String.fromEnvironment('ZG_NOW');
final Duration _off = _zg.isEmpty ? Duration.zero : DateTime.parse(_zg).difference(DateTime.now());
DateTime zgNow() => DateTime.now().add(_off);
