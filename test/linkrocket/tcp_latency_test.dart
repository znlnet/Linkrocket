import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/features/linkrocket/tcp_latency.dart';

void main() {
  test('only unambiguous TCP endpoints from the current source, deduplicated by destination', () async {
    final targets = tcpTargets(
      jsonEncode({
        'outbounds': [
          for (final tag in ['one', 'two', 'unknown', 'duplicate', 'duplicate'])
            {'type': 'vless', 'tag': tag, 'server': 'Example.Invalid', 'server_port': '443', 'uuid': 'private'},
          {'type': 'vless', 'tag': 'three', 'server': '[::1]', 'server_port': 81},
          for (final kind in ['tuic', 'wireguard', 'hysteria2', 'selector', 'direct'])
            {'type': kind, 'tag': kind, 'server': 'localhost', 'server_port': 8000},
          {'type': 'socks', 'tag': 'four', 'server': 'user:password@localhost', 'server_port': 99},
        ],
      }),
      {'one', 'two', 'three', 'four', 'duplicate', 'tuic', 'wireguard', 'hysteria2', 'selector', 'direct'},
    );
    expect(targets.keys, orderedEquals(['one', 'two', 'three']));
    expect(targets['three'], (host: '::1', port: 81));
    var count = 0;
    final values = await probeTcp(
      targets,
      connect: (endpoint) async {
        count++;
        if (endpoint.port == 81) throw const SocketException('unreachable');
        return 32;
      },
    );
    expect(count, 2);
    expect(values, {'one': 32, 'two': 32, 'three': 65000});
    expect(tcpTargets('bad', {'one'}), isEmpty);
  });
  test('native desktop direct probe sends no application bytes', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = server.first.then((c) async {
      final bytes = await c.fold<int>(0, (count, chunk) => count + chunk.length);
      c.destroy();
      return bytes;
    });
    final results = await probeTcp({'fixture': (host: '127.0.0.1', port: server.port)});
    expect(results['fixture'], inInclusiveRange(1, 64999));
    expect(await received, 0);
  });
  test('VLESS is the only enabled node adapter', () {
    expect(parseImport('https://example.invalid/list').remote, isTrue);
    expect(enabledProtocols.keys, orderedEquals(['vless']));
    for (final scheme in ['ss', 'vmess', 'trojan', 'socks', 'tuic', 'wireguard', 'hysteria2', 'anytls']) {
      expect(() => parseImport('$scheme://password@a.invalid:443'), throwsFormatException);
    }
  });
}
