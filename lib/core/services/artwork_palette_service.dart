import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// A small least-recently-used map. Reading a key makes it the newest entry,
/// and adding past [capacity] drops the oldest one.
class LruCache<K, V> {
  final int capacity;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  LruCache(this.capacity) : assert(capacity > 0);

  int get length => _map.length;

  bool containsKey(K key) => _map.containsKey(key);

  V? operator [](K key) {
    final value = _map.remove(key);
    if (value == null) return null;
    _map[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  V? remove(K key) => _map.remove(key);
}

/// Builds a [ColorScheme] from a track's artwork, so the player can take on
/// the colors of the cover, and computes BetterPlayer-style 90th-percentile
/// luminance Auto-Blackout factors so ultra-bright covers stay legible.
class ArtworkPaletteService {
  final LruCache<String, Future<ColorScheme?>> _cache = LruCache(30);
  final LruCache<String, Future<double>> _blackoutCache = LruCache(40);

  /// Pure helper computing the Auto-Blackout multiplier from a list of Rec.709
  /// relative luminances in `[0, 1]`. Returns `1.0` when the 90th percentile is
  /// `<= 0.30`; otherwise clamps `0.30 / p90` into `[0.40, 1.0]`.
  @visibleForTesting
  static double computeBlackoutFactor(List<double> luminances) {
    if (luminances.isEmpty) return 1.0;
    final sorted = List<double>.from(luminances)..sort();
    final idx = ((sorted.length - 1) * 0.90).round().clamp(0, sorted.length - 1);
    final p90 = sorted[idx].clamp(0.0, 1.0);
    if (p90 <= 0.30) return 1.0;
    return (0.30 / p90).clamp(0.40, 1.0);
  }

  /// Cached brightness dampening factor (`0.40..1.0`) for [url]. `1.0` means
  /// no extra darkening; lower values indicate brighter artwork needing a scrim.
  Future<double> blackoutFactorFor(String? url) {
    if (url == null || url.isEmpty) return Future.value(1.0);
    final cached = _blackoutCache[url];
    if (cached != null) return cached;

    final future = _computeBlackout(url).then((factor) {
      return factor;
    });
    _blackoutCache[url] = future;
    return future;
  }

  Future<double> _computeBlackout(String url) async {
    try {
      final provider = ResizeImage(
        CachedNetworkImageProvider(url, maxWidth: 64),
        width: 32,
        height: 32,
      );
      final stream = provider.resolve(const ImageConfiguration());
      final completer = Completer<ui.Image?>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) completer.complete(info.image.clone());
          stream.removeListener(listener);
        },
        onError: (_, __) {
          if (!completer.isCompleted) completer.complete(null);
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);
      final img = await completer.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          stream.removeListener(listener);
          return null;
        },
      );
      if (img == null) return 1.0;
      try {
        final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return 1.0;
        final w = img.width;
        final h = img.height;
        final bytes = data.buffer.asUint8List();
        final samples = <double>[];
        for (var y = 0; y < h; y++) {
          final inCenterY = y >= h * 0.2 && y <= h * 0.8;
          for (var x = 0; x < w; x++) {
            final i = (y * w + x) * 4;
            if (i + 2 >= bytes.length) continue;
            final r = bytes[i] / 255.0;
            final g = bytes[i + 1] / 255.0;
            final b = bytes[i + 2] / 255.0;
            final lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            samples.add(lum);
            final inCenterX = x >= w * 0.2 && x <= w * 0.8;
            if (inCenterX && inCenterY) {
              samples.add(lum); // center-weighted 2x
            }
          }
        }
        return computeBlackoutFactor(samples);
      } finally {
        img.dispose();
      }
    } catch (_) {
      return 1.0;
    }
  }

  /// The scheme for the image at [url], or null when there is no image or it
  /// can't be loaded. Never throws.
  Future<ColorScheme?> schemeFor(String? url, Brightness brightness) {
    if (url == null || url.isEmpty) return Future.value(null);
    final key = '$url|${brightness.name}';
    final cached = _cache[key];
    if (cached != null) return cached;

    final future = _build(url, brightness).then((scheme) {
      // Don't keep failures: the network may be back next time.
      if (scheme == null) _cache.remove(key);
      return scheme;
    });
    _cache[key] = future;
    return future;
  }

  Future<ColorScheme?> _build(String url, Brightness brightness) async {
    try {
      return await ColorScheme.fromImageProvider(
        provider: ResizeImage(
          CachedNetworkImageProvider(url, maxWidth: 64),
          width: 32,
          height: 32,
        ),
        brightness: brightness,
      );
    } catch (e) {
      print('ArtworkPaletteService: no palette for $url ($e)');
      return null;
    }
  }
}
