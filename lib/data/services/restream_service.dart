import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../domain/entities/sermon.dart';
import 'api_service.dart';

class AudioRestreamInfo {
  final int id;
  final String title;
  final bool isLive;
  final bool isLooping;
  final int offsetSeconds;
  final int durationSeconds;
  final int listenerCount;
  final Sermon sermon;

  const AudioRestreamInfo({
    required this.id,
    required this.title,
    required this.isLive,
    required this.isLooping,
    required this.offsetSeconds,
    required this.durationSeconds,
    required this.listenerCount,
    required this.sermon,
  });

  factory AudioRestreamInfo.fromJson(Map<String, dynamic> json) {
    final sermonJson = json['sermon'] as Map<String, dynamic>;
    return AudioRestreamInfo(
      id: json['id'] as int,
      title: (json['title'] as String?) ?? (sermonJson['title'] as String? ?? 'Live Rebroadcast'),
      isLive: json['is_live'] == true,
      isLooping: json['is_looping'] == true,
      offsetSeconds: (json['offset_seconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      listenerCount: (json['listener_count'] as num?)?.toInt() ?? 0,
      sermon: Sermon.fromJson(sermonJson),
    );
  }
}

class RestreamFetchResult {
  final AudioRestreamInfo? info;
  final bool requestSucceeded;

  const RestreamFetchResult({this.info, required this.requestSucceeded});
}

class RestreamService {
  static final RestreamService _instance = RestreamService._internal();
  factory RestreamService() => _instance;
  RestreamService._internal();

  final ApiService _api = ApiService();
  String? _cachedClientId;

  Future<String> _getClientId() async {
    if (_cachedClientId != null) return _cachedClientId!;
    try {
      final prefs = await SharedPreferences.getInstance();
      const key = 'restream_client_id';
      var id = prefs.getString(key);
      if (id == null || id.isEmpty) {
        final rand = Random().nextInt(1 << 31);
        id = '${DateTime.now().millisecondsSinceEpoch}_$rand';
        await prefs.setString(key, id);
      }
      _cachedClientId = id;
      return id;
    } catch (_) {
      return '${DateTime.now().millisecondsSinceEpoch}';
    }
  }

  Future<RestreamFetchResult> fetchActiveRestreamResult() async {
    try {
      final resp = await http
          .get(
            Uri.parse('${ApiConstants.baseUrl}${ApiConstants.audioRestreamActive}'),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        if (data['is_live'] == true && data['sermon'] != null) {
          return RestreamFetchResult(
            info: AudioRestreamInfo.fromJson(data),
            requestSucceeded: true,
          );
        }
        return const RestreamFetchResult(info: null, requestSucceeded: true);
      }
    } catch (e) {
      debugPrint('RestreamService.fetchActiveRestream error: $e');
    }
    return const RestreamFetchResult(info: null, requestSucceeded: false);
  }

  Future<AudioRestreamInfo?> fetchActiveRestream() async {
    final result = await fetchActiveRestreamResult();
    return result.info;
  }

  Future<({bool isLive, int? listenerCount})> sendHeartbeatStatus(
    int restreamId,
  ) async {
    try {
      final clientId = await _getClientId();
      var res = await _api
          .post(ApiConstants.audioRestreamHeartbeat(restreamId), {
            'client_id': clientId,
          })
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 401) {
        res = await _api
            .postPublic(ApiConstants.audioRestreamHeartbeat(restreamId), {
              'client_id': clientId,
            })
            .timeout(const Duration(seconds: 8));
      }
      if (res.statusCode == 404) {
        return (isLive: false, listenerCount: null);
      }
      if (res.isSuccess) {
        final isLive = res.data['is_live'] != false;
        final count = (res.data['listener_count'] as num?)?.toInt();
        return (isLive: isLive, listenerCount: count);
      }
    } catch (_) {}
    return (isLive: true, listenerCount: null);
  }

  Future<int?> sendHeartbeat(int restreamId) async {
    final status = await sendHeartbeatStatus(restreamId);
    return status.listenerCount;
  }
}
