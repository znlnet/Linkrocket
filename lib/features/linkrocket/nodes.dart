import 'dart:convert';

String protocolLabel(String protocol) {
  final key = protocol.toLowerCase();
  const labels = {
    'vmess': 'VMess',
    'xvmess': 'VMess',
    'xvless': 'VLESS',
    'ss': 'Shadowsocks',
    'shadowsocks': 'Shadowsocks',
    'xshadowsocks': 'Shadowsocks',
    'shadowsocksr': 'ShadowsocksR',
    'wireguard': 'WireGuard',
    'wg': 'WireGuard',
    'trojan': 'Trojan',
    'xtrojan': 'Trojan',
    'shadowtls': 'ShadowTLS',
    'hysteria': 'Hysteria',
    'hysteria2': 'Hysteria2',
    'hy2': 'Hysteria2',
    'anytls': 'AnyTLS',
    'naive': 'Naive',
    'mieru': 'Mieru',
    'xsocks': 'SOCKS',
    'tor': 'Tor',
  };
  return labels[key] ?? key.toUpperCase();
}

/// An index entry never contains a URI, credential or machine address.
class RocketNode {
  const RocketNode(
    this.profile,
    this.tag,
    this.source,
    this.protocol, {
    this.ms = 0,
    this.flag = '',
    this.isFallback = false,
  });
  final String profile;
  final String tag;
  final String source;
  final String protocol;
  final String flag;
  final int ms;
  final bool isFallback;
  String get id => jsonEncode([profile, tag]);
  bool get remote => source.isNotEmpty;
  String get kind => protocolLabel(protocol);
  String get caption => [if (kind.isNotEmpty) kind, if (remote) source else '手动添加'].join(' · ');
  String get country {
    if (RegExp(r'^[A-Za-z]{2}$').hasMatch(flag)) return flag.toLowerCase();
    final emoji = tag.runes.where((c) => c >= 0x1f1e6 && c <= 0x1f1ff).take(2).toList();
    if (emoji.length == 2) return String.fromCharCodes(emoji.map((c) => c - 0x1f1e6 + 97));
    const names = {
      '日本': 'jp',
      '东京': 'jp',
      '香港': 'hk',
      '美国': 'us',
      '德国': 'de',
      '英国': 'gb',
      '法国': 'fr',
      '新加坡': 'sg',
      '台湾': 'tw',
      '韩国': 'kr',
      '加拿大': 'ca',
      '澳大利亚': 'au',
      '荷兰': 'nl',
      '印度': 'in',
      '中国': 'cn',
      '瑞士': 'ch',
      '台灣': 'tw',
      '台北': 'tw',
      '澳门': 'mo',
      '澳門': 'mo',
      '大阪': 'jp',
      '韓國': 'kr',
      '首尔': 'kr',
      '洛杉矶': 'us',
      '纽约': 'us',
      '伦敦': 'gb',
      '越南': 'vn',
      '印尼': 'id',
      '马来西亚': 'my',
      '泰国': 'th',
      '俄罗斯': 'ru',
      '菲律宾': 'ph',
      '土耳其': 'tr',
      '巴西': 'br',
      '意大利': 'it',
      '西班牙': 'es',
      '瑞典': 'se',
      '新西兰': 'nz',
    };
    for (final e in names.entries) {
      if (tag.contains(e.key)) return e.value;
    }
    final english = tag.toLowerCase();
    for (final e in const {
      'hong kong': 'hk',
      'hongkong': 'hk',
      'taiwan': 'tw',
      'taipei': 'tw',
      'tokyo': 'jp',
      'japan': 'jp',
      'osaka': 'jp',
      'singapore': 'sg',
      'korea': 'kr',
      'seoul': 'kr',
      'america': 'us',
      'united states': 'us',
      'los angeles': 'us',
      'san jose': 'us',
      'london': 'gb',
      'frankfurt': 'de',
      'berlin': 'de',
      'paris': 'fr',
      'sydney': 'au',
      'toronto': 'ca',
      'amsterdam': 'nl',
    }.entries) {
      if (english.contains(e.key)) return e.value;
    }
    return RegExp(
          r'(?:^|[^a-z])(JP|US|USA|UK|GB|SG|FR|NL|DE|TW|KR|HK|CN|AU|CA|IN|IT|RU|TH|VN|MO|MY|BR|TR|CH|PH|ID|NZ|SE|ES)(?=[^a-z]|$)',
          caseSensitive: false,
        ).firstMatch(tag)?.group(1)?.toLowerCase().replaceAll('uk', 'gb').replaceAll('usa', 'us') ??
        '';
  }

  String get name => tag;
}

List<RocketNode> indexProfile(String profile, String source, String content) {
  const skip = {'direct', 'bypass', 'block', 'dns', 'selector', 'urltest', 'loadbalance', 'fallback'};
  final nodes = <String, RocketNode>{};
  try {
    final data = jsonDecode(content);
    if (data is! Map) return [];
    for (final section in ['outbounds', 'endpoints']) {
      final list = data[section];
      if (list is! List) continue;
      for (final row in list) {
        if (row is! Map) continue;
        final type = row['type'];
        final tag = row['tag'];
        if (type is! String || tag is! String || tag.trim().isEmpty || skip.contains(type) || tag.contains('://')) {
          continue;
        }
        nodes[tag] = RocketNode(profile, tag, source, type);
      }
    }
  } on FormatException {
    return [];
  }
  return nodes.values.toList(growable: false);
}

List<RocketNode> filterNodes(List<RocketNode> all, Set<String> stars, int tab, String query, int order) {
  final q = query.toLowerCase().trim();
  final out = all.where((n) {
    if (tab == 1 && !stars.contains(n.id) || tab == 2 && n.remote || tab == 3 && !n.remote) return false;
    return [n.tag, n.caption, n.country].any((s) => s.toLowerCase().contains(q));
  }).toList();
  if (order == 1) out.sort((a, b) => (a.ms == 0 ? 100000 : a.ms).compareTo(b.ms == 0 ? 100000 : b.ms));
  if (order == 2) out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

class RocketImport {
  const RocketImport(this.text, {this.name = '', this.interval = 12});
  final String text;
  final String name;
  final int interval;
  bool get remote =>
      !text.contains('\n') && text.toLowerCase().startsWith('https://') && Uri.tryParse(text)?.userInfo == '';
}

/// The full parser and validation still run in Hiddify Core.
RocketImport parseImport(String raw, {String name = '', int hours = 12, bool subscription = false}) {
  final text = raw.trim();
  final uri = Uri.tryParse(text);
  if (!text.contains('\n') && uri != null && uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty) {
    return RocketImport(text, name: name.trim(), interval: hours);
  }
  if (subscription) throw const FormatException('请填写有效的 HTTPS 订阅地址');
  final lines = const LineSplitter().convert(text).map((e) => e.trim()).where((e) => e.isNotEmpty);
  if (text.isEmpty ||
      !lines.every((l) {
        final scheme = l.split('://').first.toLowerCase();
        if (!l.contains('://') || l.length > 65536 || l.contains('\x00')) return false;
        if (const {
          'vmess',
          'ss',
          'ssr',
          'trojan',
          'socks',
          'socks5',
          'hy',
          'hysteria',
          'hy2',
          'hysteria2',
          'tuic',
          'wireguard',
          'wg',
          'awg',
          'anytls',
          'ssh',
          'naive+https',
          'naive+quic',
          'mieru',
          'shadowtls',
        }.contains(scheme)) {
          return l.length > scheme.length + 3;
        }
        final u = Uri.tryParse(l);
        return u != null &&
            const {'vless', 'http', 'https'}.contains(u.scheme) &&
            u.host.isNotEmpty &&
            u.hasPort &&
            u.port > 0 &&
            u.port <= 65535 &&
            u.userInfo.isNotEmpty;
      })) {
    throw const FormatException('请输入支持的节点链接或 HTTPS 订阅地址');
  }
  return RocketImport(lines.join('\n'));
}

String manualUri(Map<String, String> v, String security, String network, bool vision) {
  final server = (v['地址'] ?? '').trim().replaceAll(RegExp(r'^\[|\]$'), '');
  final port = int.tryParse(v['端口'] ?? '') ?? 0;
  final id = (v['UUID'] ?? '').trim();
  if (server.isEmpty || RegExp(r'[\s/?#@]').hasMatch(server) || port < 1 || port > 65535) {
    throw const FormatException('请检查服务器地址和端口');
  }
  if (!RegExp(r'^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$', caseSensitive: false).hasMatch(id)) {
    throw const FormatException('请检查 UUID 格式');
  }
  final opts = {'type': network, 'security': security, 'encryption': 'none'};
  void add(String key, String field) {
    final s = v[field]?.trim() ?? '';
    if (s.isNotEmpty) opts[key] = s;
  }

  if (security != 'none') {
    add('sni', 'SNI');
    opts['fp'] = 'chrome';
  }
  if (security == 'reality') {
    add('pbk', '公钥');
    add('sid', 'Short ID');
    if (opts['sni'] == null || opts['pbk'] == null) throw const FormatException('请填写 SNI 和 REALITY 公钥');
  }
  if (vision && network == 'tcp' && security != 'none') opts['flow'] = 'xtls-rprx-vision';
  if (network == 'ws') {
    add('path', '路径');
    add('host', 'Host');
  }
  if (network == 'grpc') add('serviceName', '服务名');
  final label = v['名称']?.trim() ?? '';
  return Uri(
    scheme: 'vless',
    userInfo: id,
    host: server,
    port: port,
    queryParameters: opts,
    fragment: label.isEmpty ? 'VLESS' : label,
  ).toString();
}
