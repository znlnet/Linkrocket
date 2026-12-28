import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';

typedef TcpTarget = ({String host, int port});

/// Temporary targets only. Never persist addresses or pass credentials to
/// native code. UDP transports and duplicate, ambiguous tags stay unmeasured.
Map<String, TcpTarget> tcpTargets(String config, Set<String> allowed) {
  final result = <String, TcpTarget>{};
  final seen = <String>{};
  try {
    final root = jsonDecode(config);
    if (root is! Map || root['outbounds'] is! List) return result;
    for (final row in root['outbounds'] as List) {
      if (row is! Map) continue;
      final tag = row['tag'];
      if (tag is! String || !allowed.contains(tag)) continue;
      if (!seen.add(tag)) {
        result.remove(tag);
        continue;
      }
      final type = row['type'];
      if (!enabledProtocols.containsKey(type) || row['quic'] == true) continue;
      final transport = row['transport'];
      if (transport is Map && transport['type'] == 'quic') continue;
      final server = row['server'];
      final port = int.tryParse('${row['server_port']}');
      if (server is! String || port == null || port < 1 || port > 65535) continue;
      final host = server.replaceFirstMapped(RegExp(r'^\[(.*)\]$'), (m) => m[1]!).toLowerCase();
      if (host.isEmpty ||
          host.length > 253 ||
          (!RegExp(r'^[a-z0-9_.-]+$').hasMatch(host) && InternetAddress.tryParse(host) == null)) {
        continue;
      }
      result[tag] = (host: host, port: port);
    }
  } on FormatException {
    return {};
  }
  return result;
}

Future<int> _direct(TcpTarget t) async {
  if (Platform.isAndroid || Platform.isIOS) {
    const channel = MethodChannel('com.hiddify.app/platform');
    return await channel.invokeMethod<int>('direct_tcp', {'host': t.host, 'port': t.port}) ?? 0;
  }
  final addresses = await InternetAddress.lookup(t.host);
  for (final address in addresses.take(2)) {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(address, t.port, timeout: const Duration(milliseconds: 1250));
      sw.stop();
      socket.destroy();
      return sw.elapsedMilliseconds.clamp(1, 65000);
    } on SocketException {
      continue;
    }
  }
  return 65000;
}

Future<Map<String, int>> probeTcp(
  Map<String, TcpTarget> targets, {
  Future<int> Function(TcpTarget) connect = _direct,
}) async {
  final queue = targets.values.toSet().iterator;
  final readings = <TcpTarget, int>{};
  final clock = Stopwatch()..start();
  Future<void> worker() async {
    while (clock.elapsedMilliseconds < 15000 && queue.moveNext()) {
      final endpoint = queue.current;
      final remaining = 15000 - clock.elapsedMilliseconds;
      if (remaining <= 0) return;
      try {
        readings[endpoint] = await connect(endpoint).timeout(Duration(milliseconds: remaining.clamp(1, 3500)));
      } on TimeoutException {
        readings[endpoint] = remaining < 3500 ? 0 : 65000;
        return;
      } on SocketException {
        readings[endpoint] = 65000;
      } on PlatformException {
        readings[endpoint] = 0;
      }
    }
  }

  await Future.wait(List.generate(targets.length.clamp(0, 8), (_) => worker()));
  return targets.map((tag, endpoint) => MapEntry(tag, readings[endpoint] ?? 0));
}
