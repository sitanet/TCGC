import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../../core/constants/api_constants.dart';
import '../../domain/entities/sermon.dart';
import 'download_service.dart';

class AudioClipService {
  static final AudioClipService _instance = AudioClipService._internal();
  factory AudioClipService() => _instance;
  AudioClipService._internal();

  Future<File?> createClip({
    required Sermon sermon,
    required Duration start,
    required Duration end,
    required Duration totalDuration,
  }) async {
    final startSec = start.inSeconds.clamp(0, 86400);
    final endSec = end.inSeconds.clamp(startSec + 1, startSec + 120);
    final totalSec = totalDuration.inSeconds > 0
        ? totalDuration.inSeconds
        : (sermon.duration.inSeconds > 0 ? sermon.duration.inSeconds : 0);

    final safeTitle = sermon.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final prefix = safeTitle.isNotEmpty
        ? safeTitle.substring(0, safeTitle.length.clamp(0, 32))
        : 'tcgc_clip';
    final tmpDir = await getTemporaryDirectory();
    final outFile = File(
      '${tmpDir.path}/${prefix}_${startSec}s_${endSec}s.mp3',
    );

    // 1. Try backend ffmpeg clipper first (works for streamed & downloaded sermons)
    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}${ApiConstants.messageClip(sermon.id)}',
      );
      final resp = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'start_seconds': startSec,
              'end_seconds': endSec,
              'total_seconds': totalSec,
            }),
          )
          .timeout(const Duration(seconds: 45));

      if (resp.statusCode >= 200 &&
          resp.statusCode < 300 &&
          resp.bodyBytes.isNotEmpty) {
        await outFile.writeAsBytes(resp.bodyBytes, flush: true);
        return outFile;
      }
    } catch (e) {
      debugPrint('AudioClipService backend clip failed: $e');
    }

    // 2. Offline fallback: slice locally downloaded MP3 file if available
    try {
      final localPath = DownloadService().getLocalPath(sermon.id);
      if (localPath != null && totalSec > 0) {
        final localFile = File(localPath);
        if (await localFile.exists()) {
          final bytes = await localFile.readAsBytes();
          final sliced = _sliceMp3Bytes(
            bytes,
            startSec.toDouble(),
            endSec.toDouble(),
            totalSec.toDouble(),
          );
          if (sliced.isNotEmpty) {
            await outFile.writeAsBytes(sliced, flush: true);
            return outFile;
          }
        }
      }
    } catch (e) {
      debugPrint('AudioClipService local slice failed: $e');
    }

    return null;
  }

  Uint8List _sliceMp3Bytes(
    Uint8List data,
    double startSec,
    double endSec,
    double totalSec,
  ) {
    if (data.isEmpty || totalSec <= 0) return Uint8List(0);
    final totalLen = data.length;
    var audioStart = 0;

    // Skip ID3v2 tag if present
    if (totalLen > 10 &&
        data[0] == 0x49 &&
        data[1] == 0x44 &&
        data[2] == 0x33) {
      final size = ((data[6] & 0x7F) << 21) |
          ((data[7] & 0x7F) << 14) |
          ((data[8] & 0x7F) << 7) |
          (data[9] & 0x7F);
      audioStart = (10 + size).clamp(0, totalLen);
    }

    final audioLen = (totalLen - audioStart).clamp(1, totalLen);
    final startRatio = (startSec / totalSec).clamp(0.0, 1.0);
    final endRatio = (endSec / totalSec).clamp(startRatio, 1.0);

    var rawStart = audioStart + (audioLen * startRatio).floor();
    var rawEnd = audioStart + (audioLen * endRatio).floor();

    // Align to MP3 frame sync (0xFF 0xE0)
    final limit = (rawStart + 8192).clamp(0, totalLen - 2);
    for (var i = rawStart; i < limit; i++) {
      if (data[i] == 0xFF && (data[i + 1] & 0xE0) == 0xE0) {
        rawStart = i;
        break;
      }
    }

    if (rawEnd <= rawStart) {
      rawEnd = (rawStart + 65536).clamp(0, totalLen);
    }

    return data.sublist(rawStart, rawEnd);
  }
}
