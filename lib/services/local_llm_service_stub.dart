import 'dart:async';
import 'local_llm_state.dart';

class LocalLLMService {
  static final LocalLLMService _instance = LocalLLMService._internal();
  factory LocalLLMService() => _instance;
  LocalLLMService._internal();

  LLMState state = LLMState.unsupported;
  double downloadProgress = 0.0;
  double loadProgress = 0.0;
  String errorMessage = 'Local LLM is not supported on Web. Please run on Android or iOS.';

  Function(LLMState, double)? onProgressUpdate;

  Future<void> init() async {
    state = LLMState.unsupported;
    onProgressUpdate?.call(state, 0.0);
  }

  Future<void> downloadModel({String? token}) async {}

  void pauseDownload() {}

  Future<void> loadModel() async {}

  Future<String> summarizeText(String text) async {
    return text;
  }

  void dispose() {}
}
