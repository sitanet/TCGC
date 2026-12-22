import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'seamless_audio_source.dart';

class MyAudioHandler extends BaseAudioHandler with SeekHandler {
  final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPlayer _player = AudioPlayer(
    audioPipeline: AudioPipeline(
      androidAudioEffects: defaultTargetPlatform == TargetPlatform.android
          ? [_loudnessEnhancer]
          : [],
    ),
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 8),
        maxBufferDuration: Duration(seconds: 25),
        bufferForPlaybackDuration: Duration(milliseconds: 100),
        bufferForPlaybackAfterRebufferDuration: Duration(seconds: 2),
        prioritizeTimeOverSizeThresholds: true,
      ),
      darwinLoadControl: DarwinLoadControl(
        automaticallyWaitsToMinimizeStalling: false,
      ),
    ),
  );
  
  // Store current audio info for reloading after system kills the source
  String? _currentUrl;
  MediaItem? _currentMediaItem;
  Duration _lastPosition = Duration.zero;
  DateTime? _liveSourceSetAt;
  bool _pausedByInterruption = false;
  bool _enhancerEnabled = false;
  double _basePlayerVolume = 1.0;

  AudioPlayer get player => _player;

  Future<void> setVolumeAndBoost(double level) async {
    final clamped = level.clamp(0.0, 2.0);
    if (clamped <= 1.0) {
      _basePlayerVolume = clamped;
      await _player.setVolume(clamped);
      if (defaultTargetPlatform == TargetPlatform.android && _enhancerEnabled) {
        try {
          await _loudnessEnhancer.setTargetGain(0.0);
          await _loudnessEnhancer.setEnabled(false);
          _enhancerEnabled = false;
        } catch (_) {}
      }
    } else {
      _basePlayerVolume = 1.0;
      await _player.setVolume(1.0);
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          // just_audio converts targetGain * 1000 into Android millibels (1.0 == 1000 mB == +10 dB).
          // Keep boost capped at +5.0 dB (0.50 == 500 mB) so broadcast peaks stay clean without clipping.
          final targetGain = (clamped - 1.0) * 0.50;
          await _loudnessEnhancer.setTargetGain(targetGain);
          if (!_enhancerEnabled) {
            await _loudnessEnhancer.setEnabled(true);
            _enhancerEnabled = true;
          }
        } catch (_) {}
      }
    }
  }

  MyAudioHandler() {
    _initAudioSession();
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    
    _player.processingStateStream.listen((state) {
      debugPrint('Audio processing state: $state');
      if (state == ProcessingState.completed) {
        if (_isLiveMode && !_liveLooping && !_userStoppedLive) {
          _scheduleLiveReconnect('stream completed unexpectedly');
          return;
        }
        // Don't call stop() - just update state, keep notification visible
        _player.pause();
        if (_player.duration != null && _player.duration! > Duration.zero) {
          _player.seek(Duration.zero);
        }
      }
    });
    
    // Track position for recovery
    _player.positionStream.listen((position) {
      _lastPosition = position;
    });
    
    // Listen for errors and auto-reconnect live radio streams
    _player.playbackEventStream.listen(
      (event) {},
      onError: (Object e, StackTrace st) {
        debugPrint('Audio playback error: $e');
        debugPrint('Stack: $st');
        if (_isLiveMode && !_userStoppedLive) {
          _scheduleLiveReconnect('playback error: $e');
        }
      },
    );
  }

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      session.interruptionEventStream.listen((event) {
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume(_basePlayerVolume * 0.5);
              break;
            case AudioInterruptionType.pause:
            case AudioInterruptionType.unknown:
              // Only remember interruption if audio was actively playing so we
              // never auto-start playback when an interruption ends while paused/idle.
              if (_player.playing) {
                pause();
                _pausedByInterruption = true;
              }
              break;
          }
        } else {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume(_basePlayerVolume);
              break;
            case AudioInterruptionType.pause:
            case AudioInterruptionType.unknown:
              if (_pausedByInterruption) {
                _pausedByInterruption = false;
                play();
              }
              break;
          }
        }
      });

      session.becomingNoisyEventStream.listen((_) {
        pause();
      });
    } catch (e) {
      debugPrint('AudioSession configuration error: $e');
    }
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        MediaControl.rewind,
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.stop,
        MediaControl.fastForward,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 3],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: event.currentIndex,
    );
  }

  /// Build an audio source without custom headers.
  /// Passing headers forces just_audio to route through a local proxy server,
  /// which breaks streaming on newer Flutter/Android builds. ExoPlayer/AVPlayer
  /// stream directly from the CDN much more reliably.
  static AudioSource buildSource(String url) {
    if (url.startsWith('file://')) {
      return AudioSource.file(Uri.parse(url).toFilePath());
    }
    if (url.startsWith('/')) {
      return AudioSource.file(url);
    }
    final safeUrl = url.trim().contains(' ') ? Uri.encodeFull(url.trim()) : url.trim();
    return ProgressiveAudioSource(
      Uri.parse(safeUrl),
      options: const ProgressiveAudioSourceOptions(
        androidExtractorOptions: AndroidExtractorOptions(
          constantBitrateSeekingEnabled: true,
          constantBitrateSeekingAlwaysEnabled: true,
        ),
      ),
    );
  }

  Future<void> setAudioSource(String url, MediaItem item) async {
    _isLiveMode = false;
    _liveReconnectTimer?.cancel();
    if (_enhancerEnabled) {
      await setVolumeAndBoost(1.0);
    }
    debugPrint('Setting audio source: $url');
    _currentUrl = url;
    _currentMediaItem = item;
    _lastPosition = Duration.zero;
    mediaItem.add(item);
    try {
      await _player.setAudioSource(buildSource(url));
      debugPrint('Audio source set successfully, duration: ${_player.duration}');
    } catch (e, st) {
      debugPrint('Error setting audio source: $e');
      debugPrint('Stack: $st');
      rethrow;
    }
  }

  Future<void> setAudioSourceWithPosition(String url, MediaItem item, Duration position) async {
    _isLiveMode = false;
    _liveReconnectTimer?.cancel();
    if (_enhancerEnabled) {
      await setVolumeAndBoost(1.0);
    }
    debugPrint('Setting audio source with position: $url at $position');
    _currentUrl = url;
    _currentMediaItem = item;
    _lastPosition = position;
    mediaItem.add(item);
    try {
      await _player.setAudioSource(
        buildSource(url),
        initialPosition: position,
      );
      debugPrint('Audio source set successfully with position');
    } catch (e, st) {
      debugPrint('Error setting audio source with position: $e');
      debugPrint('Stack: $st');
      rethrow;
    }
  }

  Future<void> setSeamlessAudioSource(SeamlessAudioSource source, MediaItem item) async {
    mediaItem.add(item);
    await _player.setAudioSource(source);
  }

  Future<void> setSeamlessAudioSourceWithPosition(SeamlessAudioSource source, MediaItem item, Duration position) async {
    mediaItem.add(item);
    await _player.setAudioSource(source, initialPosition: position);
  }

  Duration? _liveInitialPosition;
  bool _liveLooping = false;
  List<String>? _livePlaylistUrls;
  int _liveInitialIndex = 0;
  bool _isLiveMode = false;
  bool _userStoppedLive = false;
  bool _isReconnectingLive = false;
  int _liveReconnectAttempts = 0;
  Timer? _liveReconnectTimer;

  void _scheduleLiveReconnect(String reason) {
    if (!_isLiveMode || _userStoppedLive || _isReconnectingLive) return;
    if (_currentUrl == null || _currentMediaItem == null) return;
    if (_liveReconnectAttempts >= 5) {
      debugPrint('Live radio max reconnect attempts reached ($reason)');
      return;
    }
    _liveReconnectTimer?.cancel();
    final delaySec = 2 + _liveReconnectAttempts;
    _liveReconnectAttempts++;
    debugPrint('Scheduling live radio reconnect #$_liveReconnectAttempts in ${delaySec}s ($reason)');
    _liveReconnectTimer = Timer(Duration(seconds: delaySec), () async {
      if (!_isLiveMode || _userStoppedLive || _currentUrl == null || _currentMediaItem == null) {
        return;
      }
      _isReconnectingLive = true;
      try {
        final resumePos = _liveInitialPosition != null ? _lastPosition : null;
        await setLiveAudioSource(
          _currentUrl!,
          _currentMediaItem!,
          initialPosition: resumePos,
          isLooping: _liveLooping,
          playlistUrls: _livePlaylistUrls,
          initialIndex: _livePlaylistUrls != null
              ? (_player.currentIndex ?? _liveInitialIndex)
              : 0,
          resetAttempts: false,
        );
        await _player.play();
        _liveReconnectAttempts = 0;
        debugPrint('Live radio reconnected successfully');
      } catch (e) {
        debugPrint('Live radio reconnect attempt failed: $e');
      } finally {
        _isReconnectingLive = false;
      }
    });
  }

  Future<void> setLiveAudioSource(
    String url,
    MediaItem item, {
    Duration? initialPosition,
    bool isLooping = false,
    List<String>? playlistUrls,
    int initialIndex = 0,
    bool resetAttempts = true,
  }) async {
    debugPrint('Setting live audio source: $url (offset=$initialPosition, loop=$isLooping, tracks=${playlistUrls?.length ?? 1})');
    _isLiveMode = true;
    _userStoppedLive = false;
    _liveReconnectTimer?.cancel();
    if (resetAttempts) _liveReconnectAttempts = 0;
    _currentUrl = url;
    _currentMediaItem = item;
    _lastPosition = initialPosition ?? Duration.zero;
    _liveInitialPosition = initialPosition;
    _liveLooping = isLooping;
    _livePlaylistUrls = playlistUrls;
    _liveInitialIndex = initialIndex;
    _liveSourceSetAt = DateTime.now();
    mediaItem.add(item);

    String encodeUrl(String raw) {
      final t = raw.trim();
      return t.contains(' ') ? Uri.encodeFull(t) : t;
    }

    final cleanPlaylist = (playlistUrls ?? const <String>[])
        .map(encodeUrl)
        .where((u) => u.isNotEmpty)
        .toList();
    final safeUrl = encodeUrl(url);
    final separator = safeUrl.contains('?') ? '&' : '?';

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        if (cleanPlaylist.length > 1) {
          await _player.setLoopMode(isLooping ? LoopMode.all : LoopMode.off);
          final safeIdx = initialIndex.clamp(0, cleanPlaylist.length - 1);
          await _player
              .setAudioSource(
                ConcatenatingAudioSource(
                  children: [
                    for (final u in cleanPlaylist)
                      AudioSource.uri(
                        Uri.parse(u),
                        tag: item,
                      ),
                  ],
                ),
                initialIndex: safeIdx,
                initialPosition: initialPosition ?? Duration.zero,
              )
              .timeout(const Duration(seconds: 18));
        } else {
          await _player.setLoopMode(isLooping ? LoopMode.one : LoopMode.off);
          final freshUrl = initialPosition != null
              ? safeUrl
              : '$safeUrl${separator}_t=${DateTime.now().millisecondsSinceEpoch}';
          await _player
              .setAudioSource(
                AudioSource.uri(
                  Uri.parse(freshUrl),
                  tag: item,
                ),
              )
              .timeout(const Duration(seconds: 16));
          if (initialPosition != null && initialPosition > Duration.zero) {
            try {
              await _player
                  .seek(initialPosition)
                  .timeout(const Duration(seconds: 6));
            } catch (seekErr) {
              debugPrint('Live initial seek skipped: $seekErr');
            }
          }
        }
        debugPrint('Live audio source set successfully (attempt ${attempt + 1})');
        return;
      } catch (e, st) {
        debugPrint('Live audio source attempt ${attempt + 1} failed: $e');
        try {
          await _player.stop().timeout(const Duration(seconds: 2));
        } catch (_) {}
        if (attempt == 1) {
          debugPrint('Stack: $st');
          rethrow;
        }
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  @override
  Future<void> play() async {
    _pausedByInterruption = false;
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {}

    // If player is in idle state, the source was released by system - reload it
    if (_player.processingState == ProcessingState.idle) {
      debugPrint('Player in idle state, reloading source...');
      if (_currentUrl != null && _currentMediaItem != null) {
        // Retry briefly in case cellular data is reconnecting right after a phone call
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            if (_currentMediaItem!.id == 'livestream') {
              await setLiveAudioSource(_currentUrl!, _currentMediaItem!);
            } else {
              await setAudioSourceWithPosition(_currentUrl!, _currentMediaItem!, _lastPosition);
            }
            await _player.play();
            debugPrint('Successfully reloaded and resumed playback');
            return;
          } catch (e) {
            debugPrint('Error reloading audio source (attempt ${attempt + 1}): $e');
            if (attempt < 2) {
              await Future.delayed(Duration(seconds: (attempt + 1) * 2));
            }
          }
        }
      } else {
        debugPrint('No previous audio to reload');
      }
      return;
    }
    try {
      // For live radio (non-restream), reconnect fresh to the live edge on resume
      if (_currentMediaItem?.id == 'livestream' &&
          _currentUrl != null &&
          _liveInitialPosition == null &&
          !_player.playing &&
          _liveSourceSetAt != null &&
          DateTime.now().difference(_liveSourceSetAt!) > const Duration(seconds: 3)) {
        await setLiveAudioSource(
          _currentUrl!,
          _currentMediaItem!,
          initialPosition: _liveInitialPosition,
          isLooping: _liveLooping,
        );
      }
      await _player.play();
    } catch (e) {
      debugPrint('Play resume failed, attempting reload: $e');
      if (_currentUrl != null && _currentMediaItem != null) {
        await Future.delayed(const Duration(seconds: 2));
        try {
          if (_currentMediaItem!.id == 'livestream') {
            await setLiveAudioSource(_currentUrl!, _currentMediaItem!);
          } else {
            await setAudioSourceWithPosition(_currentUrl!, _currentMediaItem!, _lastPosition);
          }
          await _player.play();
        } catch (e2) {
          debugPrint('Retry reload failed: $e2');
        }
      }
    }
  }

  @override
  Future<void> pause() async {
    _pausedByInterruption = false;
    _userStoppedLive = true;
    _liveReconnectTimer?.cancel();
    _lastPosition = _player.position; // Save position before pause
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    _pausedByInterruption = false;
    _isLiveMode = false;
    _userStoppedLive = true;
    _liveReconnectTimer?.cancel();
    _lastPosition = _player.position; // Save position before stop
    try {
      await _player.stop();
    } catch (e) {
      debugPrint('Error stopping player: $e');
    }
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> fastForward() => _player.seek(_player.position + const Duration(seconds: 10));

  @override
  Future<void> rewind() => _player.seek(_player.position - const Duration(seconds: 10));

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<double> get speedStream => _player.speedStream;
  
  Duration get position => _player.position;
  Duration? get duration => _player.duration;
  bool get playing => _player.playing;
  ProcessingState get processingState => _player.processingState;
  double get speed => _player.speed;

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);
}
