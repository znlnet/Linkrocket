import 'dart:convert';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

// Offline CanvasKit has no system font fallback. Let the host render a
// complete grapheme, including regional pairs, modifiers and joiners.
final _cache = <String, Uint8List>{};
final _canvas = web.HTMLCanvasElement()
  ..width = 80
  ..height = 80;

Uint8List? emojiPng(String cluster) {
  final cached = _cache[cluster];
  if (cached != null) return cached;
  try {
    final ctx = _canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    ctx
      ..clearRect(0, 0, 80, 80)
      ..font = '56px "Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif'
      ..textAlign = 'center'
      ..textBaseline = 'middle'
      ..fillText(cluster, 40, 40);
    final png = base64Decode(_canvas.toDataURL().split(',').last);
    if (_cache.length >= 128) _cache.remove(_cache.keys.first);
    return _cache[cluster] = png;
  } on Object {
    return null;
  }
}
