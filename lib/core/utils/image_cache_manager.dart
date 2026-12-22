import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

class TcgcImageCacheManager extends CacheManager with ImageCacheManager {
  TcgcImageCacheManager(super.config);
}

/// Custom cache manager for images that preserves instant loading of active
/// flyers, thumbnails, and portraits while keeping total disk storage bounded.
class CustomImageCacheManager {
  static const key = 'tcgcImageCache';
  static const ministerKey = 'tcgcMinisterImageCache';

  static TcgcImageCacheManager? _instance;
  static TcgcImageCacheManager? _ministersInstance;

  /// Get the singleton instance of the general image cache manager
  static TcgcImageCacheManager get instance {
    _instance ??= TcgcImageCacheManager(
      Config(
        key,
        stalePeriod: const Duration(days: 14),
        maxNrOfCacheObjects: 180,
        repo: JsonCacheInfoRepository(databaseName: key),
        fileService: HttpFileService(),
      ),
    );
    return _instance!;
  }

  /// Dedicated persistent cache manager for minister/speaker portraits so they
  /// stay ready instantaneously without eviction by chat/announcement flyers.
  static TcgcImageCacheManager get ministersInstance {
    _ministersInstance ??= TcgcImageCacheManager(
      Config(
        ministerKey,
        stalePeriod: const Duration(days: 60),
        maxNrOfCacheObjects: 180,
        repo: JsonCacheInfoRepository(databaseName: ministerKey),
        fileService: HttpFileService(),
      ),
    );
    return _ministersInstance!;
  }

  static Future<int> _dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    int bytes = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            bytes += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return bytes;
  }

  static Future<void> _pruneOldestToLimit(Directory dir, int maxBytes, int targetBytes) async {
    if (!await dir.exists()) return;
    final files = <File>[];
    final stats = <File, FileStat>{};
    int total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          final st = await entity.stat();
          files.add(entity);
          stats[entity] = st;
          total += st.size;
        } catch (_) {}
      }
    }
    if (total <= maxBytes) return;
    files.sort((a, b) {
      final ma = stats[a]?.modified ?? DateTime(0);
      final mb = stats[b]?.modified ?? DateTime(0);
      return ma.compareTo(mb);
    });
    for (final f in files) {
      if (total <= targetBytes) break;
      final size = stats[f]?.size ?? 0;
      try {
        await f.delete();
        total -= size;
      } catch (_) {}
    }
  }

  /// Lazily trims oldest general image cache files only when exceeding 45 MB
  /// so recently viewed images always stay on disk for instant load.
  static Future<void> enforceDiskBudget() async {
    if (kIsWeb) return;
    try {
      final tempDir = await getTemporaryDirectory();
      final generalDir = Directory('${tempDir.path}/$key');
      await _pruneOldestToLimit(generalDir, 45 * 1024 * 1024, 30 * 1024 * 1024);

      final defaultCacheDir = Directory('${tempDir.path}/libCachedImageData');
      await _pruneOldestToLimit(defaultCacheDir, 20 * 1024 * 1024, 10 * 1024 * 1024);
    } catch (e) {
      debugPrint('ImageCache disk budget check error: $e');
    }
  }

  /// Calculate total temporary cache bytes (images + temp audio/media, excluding user downloads).
  static Future<int> getTemporaryCacheBytes() async {
    if (kIsWeb) return 0;
    try {
      final tempDir = await getTemporaryDirectory();
      final folders = [
        Directory('${tempDir.path}/$key'),
        Directory('${tempDir.path}/$ministerKey'),
        Directory('${tempDir.path}/libCachedImageData'),
        Directory('${tempDir.path}/audio_buffer_cache'),
        Directory('${tempDir.path}/audio_cache'),
        Directory('${tempDir.path}/audio_3min_cache'),
      ];
      int total = 0;
      for (final d in folders) {
        total += await _dirSize(d);
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// Clear temporary media & image caches on user request without touching downloaded sermons.
  static Future<void> clearAllTemporaryCaches() async {
    if (kIsWeb) return;
    try {
      await instance.emptyCache();
    } catch (_) {}
    try {
      await ministersInstance.emptyCache();
    } catch (_) {}
    try {
      final tempDir = await getTemporaryDirectory();
      for (final name in [
        key,
        ministerKey,
        'libCachedImageData',
        'audio_buffer_cache',
        'audio_cache',
        'audio_3min_cache',
      ]) {
        final d = Directory('${tempDir.path}/$name');
        if (await d.exists()) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
