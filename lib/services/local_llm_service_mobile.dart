import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart' hide CancelToken;
import 'package:flutter_gemma/core/domain/model_source.dart';
import 'local_llm_state.dart';

/// LocalLLMService using flutter_gemma for real on-device LLM inference.
///
/// Flow:
/// 1. User taps Download → downloads a lightweight 270M Gemma model (no gating/tokens required!)
/// 2. User taps Load     → loads model into memory with progress animation
/// 3. App calls summarizeText() → real Gemma on-device inference, no internet needed
class LocalLLMService {
  static final LocalLLMService _instance = LocalLLMService._internal();
  factory LocalLLMService() => _instance;
  LocalLLMService._internal();

  LLMState state = LLMState.uninitialized;
  double downloadProgress = 0.0;
  double loadProgress = 0.0;
  String errorMessage = '';

  InferenceModel? _model;
  StreamSubscription<DownloadProgress>? _downloadSub;

  // Upgraded to a 2B Instruction-Tuned model (~1.3GB) for proper summarization
  // Completely public community repository (No Hugging Face Token required!)
  static const String _modelUrl =
      'https://huggingface.co/iamhomy/gemma-2b-it-cpu-int4.bin/resolve/main/gemma-2b-it-cpu-int4.bin';
  static const String _modelName = 'gemma-2b-it-cpu-int4.bin';

  final Dio _dio = Dio();
  CancelToken? _cancelToken;

  Function(LLMState, double)? onProgressUpdate;

  void _updateState(LLMState newState, {double? progress, String? error}) {
    state = newState;
    if (progress != null) {
      if (newState == LLMState.downloading) downloadProgress = progress;
      if (newState == LLMState.loading) loadProgress = progress;
    }
    if (error != null) errorMessage = error;
    onProgressUpdate?.call(state, progress ?? 0.0);
  }

  Future<void> init() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_modelName');
      if (await file.exists()) {
        _updateState(LLMState.downloaded);
      } else {
        _updateState(LLMState.uninitialized);
      }
    } catch (e) {
      _updateState(LLMState.error, error: 'Init error: $e');
    }
  }

  Future<void> downloadModel({String? token}) async {
    _updateState(LLMState.downloading, progress: 0.0);
    try {
      final dir = await getApplicationDocumentsDirectory();
      final savePath = '${dir.path}/$_modelName';
      _cancelToken = CancelToken();

      int lastUpdate = 0;
      await _dio.download(
        _modelUrl,
        savePath,
        cancelToken: _cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastUpdate > 200 || received == total) {
              lastUpdate = now;
              double progress = (received / total).clamp(0.0, 1.0);
              _updateState(LLMState.downloading, progress: progress);
            }
          }
        },
      );
      _updateState(LLMState.downloaded);
    } catch (e) {
      if (e is DioException && CancelToken.isCancel(e)) {
        _updateState(LLMState.paused);
      } else {
        _updateState(LLMState.error, error: e.toString());
      }
    }
  }

  void pauseDownload() {
    _cancelToken?.cancel();
    _cancelToken = null;
    _updateState(LLMState.paused);
  }

  Future<void> loadModel() async {
    if (state != LLMState.downloaded) return;
    _updateState(LLMState.loading, progress: 0.0);

    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_modelName');

      final spec = InferenceModelSpec(
        name: _modelName,
        modelSource: ModelSource.file(file.path),
        modelType: ModelType.gemmaIt,
        fileType: ModelFileType.binary,
      );

      // Register the file into flutter_gemma's internal DB and set as active
      await FlutterGemmaPlugin.instance.modelManager.ensureModelReadyFromSpec(spec);

      // Animate loading progress while model initializes
      for (int i = 1; i <= 4; i++) {
        await Future.delayed(const Duration(milliseconds: 250));
        _updateState(LLMState.loading, progress: i / 5.0);
      }

      _model = await FlutterGemma.getActiveModel(
        maxTokens: 512,
        preferredBackend: PreferredBackend.cpu,
      );

      _updateState(LLMState.loading, progress: 1.0);
      await Future.delayed(const Duration(milliseconds: 100));
      _updateState(LLMState.ready);
    } catch (e) {
      _updateState(LLMState.error, error: 'Load error: $e');
    }
  }

  /// Run real on-device Gemma inference to summarize the journal note.
  Future<String> summarizeText(String text) async {
    if (state != LLMState.ready || _model == null) {
      debugPrint('LocalLLMService: Cannot summarize, state is $state, model is $_model');
      return text;
    }
    if (text.trim().isEmpty) return text;

    try {
      debugPrint('LocalLLMService: Creating session for summarization...');
      final session = await _model!.createSession(
        temperature: 0.3,
        topK: 1,
        randomSeed: 42,
      );

      // Gemma IT chat format prompt
      final fullPrompt =
          '<start_of_turn>user\nSummarize this text in 1 or 2 sentences:\n$text<end_of_turn>\n<start_of_turn>model\n';

      debugPrint('LocalLLMService: Adding query chunk. Prompt length: ${fullPrompt.length}');
      await session.addQueryChunk(
        Message.text(text: fullPrompt, isUser: true),
      );
      
      debugPrint('LocalLLMService: Calling getResponse...');
      final summary = await session.getResponse();
      debugPrint('LocalLLMService: Raw summary response from model: "$summary"');
      
      await session.close();

      // Strip any residual model tokens
      final cleaned = summary.trim().replaceAll(RegExp(r'<[^>]+>'), '');
      debugPrint('LocalLLMService: Cleaned summary output: "$cleaned"');
      
      return cleaned.isEmpty ? text : cleaned;
    } catch (e, stack) {
      debugPrint('LocalLLMService ERROR in summarizeText: $e\n$stack');
      rethrow;
    }
  }

  void dispose() {
    _downloadSub?.cancel();
    _model?.close();
    _model = null;
  }
}
