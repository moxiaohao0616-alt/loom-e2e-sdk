import 'types.dart';

/// 环境描述符 JSON(已 jsonDecode 的 Map)↔ [EnvironmentDescriptor]。
/// 容错:缺字段给默认值,坏结构抛 FormatException。
class DescriptorCodec {
  static EnvironmentDescriptor parse(Map<String, dynamic> root) {
    final envObj = root['environment'];
    if (envObj is! Map) {
      throw const FormatException('descriptor 缺少 environment');
    }

    final baseUrls = <String, String>{};
    final b = envObj['baseUrls'];
    if (b is Map) {
      b.forEach((k, v) => baseUrls['$k'] = '${v ?? ''}');
    }

    final hostMappings = <HostMapping>[];
    final hm = envObj['hostMappings'];
    if (hm is List) {
      for (final m in hm) {
        if (m is Map) {
          final from = '${m['from'] ?? ''}';
          final to = '${m['to'] ?? ''}';
          if (from.isNotEmpty && to.isNotEmpty) hostMappings.add(HostMapping(from, to));
        }
      }
    }

    final featureFlags = <String, bool>{};
    final ff = envObj['featureFlags'];
    if (ff is Map) {
      ff.forEach((k, v) => featureFlags['$k'] = v == true);
    }

    final variables = <String, String>{};
    final va = envObj['variables'];
    if (va is Map) {
      va.forEach((k, v) => variables['$k'] = '${v ?? ''}');
    }

    final environment = EnvironmentSpec(
      name: '${envObj['name'] ?? 'unknown'}',
      isProd: envObj['isProd'] == true,
      baseUrls: baseUrls,
      hostMappings: hostMappings,
      featureFlags: featureFlags,
      variables: variables,
      allowInsecureTLS: envObj['allowInsecureTLS'] == true,
    );

    ReportSpec? report;
    final r = root['report'];
    if (r is Map) {
      final url = '${r['callbackUrl'] ?? ''}';
      final tok = '${r['callbackToken'] ?? ''}';
      if (url.isNotEmpty) report = ReportSpec(url, tok);
    }

    ExpectedApp? expectedApp;
    final a = root['expectedApp'];
    if (a is Map) {
      String? nonEmpty(dynamic v) {
        final s = v == null ? '' : '$v';
        return s.isEmpty ? null : s;
      }

      expectedApp = ExpectedApp(
        android: nonEmpty(a['android']),
        ios: nonEmpty(a['ios']),
        harmony: nonEmpty(a['harmony']),
      );
    }

    return EnvironmentDescriptor(
      schemaVersion: root['schemaVersion'] is int ? root['schemaVersion'] as int : 1,
      runId: '${root['runId'] ?? ''}',
      environment: environment,
      report: report,
      expectedApp: expectedApp,
    );
  }
}
