import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_builtin_ai/flutter_edge_ai_builtin_ai.dart';

import 'llm_provider.dart';

/// OS-level AI (Gemini Nano on supported Android devices, Apple Foundation
/// Models on supported iPhones). Zero download for the app itself.
class BuiltInProvider implements LlmProvider {
  static bool _engineReady = false;
  static bool _modelInstalled = false;

  @override
  String get id => 'builtin';
  @override
  String get label => 'On-device AI (built in)';

  /// Call once at startup.
  static Future<void> initEngine() async {
    try {
      await FlutterEdgeAi.initialize(
          inferenceEngines: const [BuiltInAiEngine()]);
      _engineReady = true;
    } catch (_) {
      _engineReady = false;
    }
  }

  @override
  Future<bool> isAvailable() async {
    if (!_engineReady) return false;
    try {
      final a = await BuiltInAi.availability();
      return a == BuiltInAiAvailability.available;
    } catch (_) {
      return false;
    }
  }

  /// True if the device supports built-in AI but needs a system download first.
  static Future<bool> needsDownload() async {
    if (!_engineReady) return false;
    try {
      final a = await BuiltInAi.availability();
      return a == BuiltInAiAvailability.downloadable ||
          a == BuiltInAiAvailability.downloading;
    } catch (_) {
      return false;
    }
  }

  static Future<void> prepare({void Function(int percent)? onProgress}) =>
      BuiltInAi.ensureReady(onProgress: onProgress);

  @override
  Future<String> complete({
    required String system,
    required List<ChatMessage> messages,
  }) async {
    try {
      if (!_modelInstalled) {
        final spec = BuiltInAiModels.forCurrentPlatform;
        if (spec == null) {
          throw const LlmException('Built-in AI is not available on this device.');
        }
        await FlutterEdgeAi.installModel(
          modelType: ModelType.general,
          fileType: ModelFileType.builtIn,
        ).fromBundled(spec.name).install();
        _modelInstalled = true;
      }
      // OS models have small context windows: send one compact prompt.
      final prompt = StringBuffer(system)..write('\n\n');
      for (final m in messages) {
        prompt.write(m.role == 'user' ? 'User: ' : 'Assistant: ');
        prompt.write(m.content);
        prompt.write('\n');
      }
      final model = await FlutterEdgeAi.getActiveModel(maxTokens: 4096);
      final session = await model.openSession();
      try {
        await session.addQueryChunk(Message(text: prompt.toString(), isUser: true));
        final out = await session.getResponse();
        if (out.trim().isEmpty) {
          throw const LlmException('Built-in AI returned an empty answer.');
        }
        return out.trim();
      } finally {
        await session.close();
      }
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Built-in AI error: $e');
    }
  }
}
