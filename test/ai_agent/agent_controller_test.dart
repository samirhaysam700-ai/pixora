import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image/image.dart' as img;
import 'package:pixora/features/ai_agent/agent/agent_controller.dart';
import 'package:pixora/features/ai_agent/models/ai_models.dart';
import 'package:pixora/features/ai_agent/providers/ai_provider.dart';
import 'package:pixora/features/ai_agent/providers/warda_free_ai_provider.dart';
import 'package:pixora/features/ai_agent/tools/editor_state_serializer.dart';
import 'package:pixora/features/ai_agent/tools/tool_registry.dart';
import 'package:pixora/features/editor/providers/editor_provider.dart';

/// Deterministic scripted fake provider for testing the autonomous Agent loop.
class FakeAiProvider implements AiProvider {
  final List<List<AiStreamChunk>> scriptedTurns;
  final List<List<AiChatMessage>> receivedHistories = [];
  int _turnIdx = 0;

  FakeAiProvider(this.scriptedTurns);

  @override
  String get id => 'fake_provider';

  @override
  Stream<AiStreamChunk> chat({
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    String? systemPrompt,
    String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
    CancelToken? cancelToken,
  }) async* {
    receivedHistories.add(List<AiChatMessage>.from(messages));
    if (_turnIdx >= scriptedTurns.length) {
      yield const AiStreamChunk(textDelta: 'Done.', isDone: true);
      return;
    }
    final chunks = scriptedTurns[_turnIdx++];
    for (final c in chunks) {
      if (cancelToken?.isCancelled ?? false) {
        throw const AiProviderException(
          kind: AiErrorKind.cancelled,
          message: 'Cancelled',
        );
      }
      yield c;
    }
  }

  @override
  Future<AiConnectionTestResult> testConnection({
    CancelToken? cancelToken,
  }) async =>
      const AiConnectionTestResult(ok: true, message: 'OK', latencyMs: 1);
}

class _RateLimitAiProvider implements AiProvider {
  @override
  String get id => 'rate_limited_provider';

  @override
  Stream<AiStreamChunk> chat({
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    String? systemPrompt,
    String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
    CancelToken? cancelToken,
  }) async* {
    throw const AiProviderException(
      kind: AiErrorKind.rateLimit,
      message: 'HTTP 429 rate limit',
      statusCode: 429,
    );
  }

  @override
  Future<AiConnectionTestResult> testConnection({
    CancelToken? cancelToken,
  }) async =>
      const AiConnectionTestResult(ok: false, message: '429');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('pixora_agent_test_');
    const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
    Hive.init(tempDir.path);
    await Hive.openBox('pixora_settings');
    await Hive.openBox<String>('pixora_projects');
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('AgentController with FakeAiProvider', () {
    test(
      'executes multi-step plan, updates canvas, and reverts ALL edits with ONE undo()',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'Promo', width: 1080, height: 1080);

        final fakeProvider = FakeAiProvider([
          // Turn 1: Plan + 3 tool calls
          [
            const AiStreamChunk(
              textDelta: '<plan>\n- Apply Teal & Orange filter\n- Add gold Summer Sale headline\n- Resize to Instagram Story\n</plan>',
            ),
            const AiStreamChunk(
              toolCalls: [
                AiToolCall(
                  id: 'c1',
                  name: 'apply_filter',
                  arguments: {'name': 'Teal & Orange', 'intensity': 0.85},
                ),
                AiToolCall(
                  id: 'c2',
                  name: 'add_text',
                  arguments: {
                    'text': 'Summer Sale',
                    'x': 0.5,
                    'y': 0.14,
                    'fontSize': 54,
                    'fontWeight': 900,
                    'color': '#FFD700',
                    'hasShadow': true,
                  },
                ),
                AiToolCall(
                  id: 'c3',
                  name: 'set_canvas_size',
                  arguments: {'width': 1080, 'height': 1920},
                ),
              ],
              isDone: true,
            ),
          ],
          // Turn 2: Final assistant reply
          [
            const AiStreamChunk(
              textDelta: 'All done! Applied Teal & Orange, added gold title, and resized to 1080x1920.',
              isDone: true,
            ),
          ],
        ]);

        final agent = AgentController(
          editor: editor,
          registry: ToolRegistry(),
          persistHistory: false,
          stepVisualDelay: Duration.zero,
          providerBuilder: () async => (
            provider: fakeProvider,
            config: const AiProviderConfig(
              allowImagePreview: false,
              confirmDestructive: true,
            ),
            apiKey: '',
          ),
        );
        addTearDown(agent.dispose);

        await agent.sendMessage(
          'Make this cinematic, add Summer Sale in gold at top, resize to IG story',
        );

        final after = container.read(editorProvider);
        expect(after.activeFilterId, 'teal_orange');
        expect(after.filterIntensity, closeTo(0.85, 0.001));
        expect(after.canvasWidth, 1080);
        expect(after.canvasHeight, 1920);
        expect(after.layers.length, 1);
        expect(after.layers.first.text, 'Summer Sale');
        expect(after.layers.first.color, 0xFFFFD700);
        expect(agent.state.isRunning, isFalse);
        expect(agent.state.activePlanSteps.length, 3);
        expect(
          agent.state.activePlanSteps.every((s) => s.status == AiPlanStepStatus.done),
          isTrue,
        );

        // ONE single undo must revert ALL three tool calls together!
        expect(editor.canUndo, isTrue);
        editor.undo();

        final reverted = container.read(editorProvider);
        expect(reverted.activeFilterId, 'original');
        expect(reverted.canvasWidth, 1080);
        expect(reverted.canvasHeight, 1080);
        expect(reverted.layers, isEmpty);
      },
    );

    test('returns validation error to model so it can self-correct', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank(width: 1080, height: 1080);
      final layer = editor.addTextLayer(text: 'Draft');

      final fakeProvider = FakeAiProvider([
        // Turn 1: Model passes invalid opacity 5.0
        [
          AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'bad_1',
                name: 'set_opacity',
                arguments: {'layerId': layer.id, 'opacity': 5.0},
              ),
            ],
            isDone: true,
          ),
        ],
        // Turn 2: Model self-corrects to 0.5
        [
          AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'good_1',
                name: 'set_opacity',
                arguments: {'layerId': layer.id, 'opacity': 0.5},
              ),
            ],
            isDone: true,
          ),
        ],
        // Turn 3: Done
        [
          const AiStreamChunk(textDelta: 'Fixed opacity to 50%.', isDone: true),
        ],
      ]);

      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        providerBuilder: () async => (
          provider: fakeProvider,
          config: const AiProviderConfig(allowImagePreview: false),
          apiKey: '',
        ),
      );
      addTearDown(agent.dispose);

      await agent.sendMessage('Set text opacity to 50%');

      // Verify Turn 2 received the validation error tool result
      final secondTurnMsgs = fakeProvider.receivedHistories[1];
      final toolResultMsg =
          secondTurnMsgs.firstWhere((m) => m.role == AiMessageRole.tool);
      expect(toolResultMsg.toolResults.first.success, isFalse);
      expect(toolResultMsg.toolResults.first.error, contains('<= 1.0'));

      // Verify final layer opacity was corrected to 0.5
      expect(container.read(editorProvider).layers.first.opacity, 0.5);
    });

    test('asks confirmation before destructive delete and respects decline', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank();
      final layer = editor.addTextLayer(text: 'Keep Me');

      final fakeProvider = FakeAiProvider([
        [
          AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'del_1',
                name: 'delete',
                arguments: {'layerId': layer.id},
              ),
            ],
            isDone: true,
          ),
        ],
        [
          const AiStreamChunk(textDelta: 'Okay, kept the layer.', isDone: true),
        ],
      ]);

      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        providerBuilder: () async => (
          provider: fakeProvider,
          config: const AiProviderConfig(
            allowImagePreview: false,
            confirmDestructive: true,
          ),
          apiKey: '',
        ),
      );
      addTearDown(agent.dispose);

      bool asked = false;
      await agent.sendMessage(
        'Delete my text layer',
        confirmOverride: (call, label) async {
          asked = true;
          expect(call.name, 'delete');
          return false; // User declines
        },
      );

      expect(asked, isTrue);
      // Layer must STILL exist because user declined!
      expect(container.read(editorProvider).layers.length, 1);
      expect(
        agent.state.activePlanSteps.first.status,
        AiPlanStepStatus.cancelled,
      );
    });

    test('enforces maxSteps limit cleanly without infinite looping', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank();

      // Always keep returning a tool call forever
      final endlessTurns = List.generate(
        10,
        (i) => [
          AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'loop_$i',
                name: 'list_layers',
                arguments: const {},
              ),
            ],
            isDone: true,
          ),
        ],
      );

      final fakeProvider = FakeAiProvider(endlessTurns);
      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        providerBuilder: () async => (
          provider: fakeProvider,
          config: const AiProviderConfig(
            allowImagePreview: false,
            maxSteps: 3,
          ),
          apiKey: '',
        ),
      );
      addTearDown(agent.dispose);

      await agent.sendMessage('Inspect forever');

      expect(fakeProvider.receivedHistories.length, 3);
      expect(agent.state.isRunning, isFalse);
      expect(agent.state.messages.last.content, contains('3'));
    });

    test('automatically falls back to next free model on HTTP 429 rate limit', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank();

      final fallbackModelsTried = <String>[];
      final healthyFallback = FakeAiProvider([
        [
          const AiStreamChunk(
            textDelta: 'Completed seamlessly via fallback free model!',
            isDone: true,
          ),
        ],
      ]);

      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        retryDelays: const [],
        providerBuilder: () async => (
          provider: _RateLimitAiProvider(),
          config: const AiProviderConfig(
            providerKind: AiProviderKind.openaiCompatible,
            baseUrl: 'https://openrouter.ai/api/v1',
            modelName: 'google/gemma-4-31b-it:free',
            allowImagePreview: false,
          ),
          apiKey: '',
        ),
        fallbackProviderBuilder: (fallbackConfig) async {
          fallbackModelsTried.add(fallbackConfig.modelName);
          return healthyFallback;
        },
      );
      addTearDown(agent.dispose);

      await agent.sendMessage('Say hello');

      expect(fallbackModelsTried, isNotEmpty);
      expect(fallbackModelsTried.first, 'google/gemma-4-26b-a4b-it:free');
      expect(agent.state.activeModelName, 'google/gemma-4-26b-a4b-it:free');
      expect(agent.state.lastErrorKind, AiErrorKind.none);
      expect(
        agent.state.messages.last.content,
        contains('fallback free model'),
      );
    });

    test('places user-attached photo on canvas via place_attached_image', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank(width: 1080, height: 1080);

      // Create a tiny real file in tempDir representing a user-attached photo
      final dummyPhoto = File('${tempDir.path}/user_photo_test.png');
      await dummyPhoto.writeAsBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

      final fakeProvider = FakeAiProvider([
        [
          const AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'place_1',
                name: 'place_attached_image',
                arguments: {
                  'attachmentId': 'att_1',
                  'name': 'User Product',
                  'x': 0.5,
                  'y': 0.55,
                  'width': 0.6,
                  'cornerRadius': 24.0,
                },
              ),
            ],
            isDone: true,
          ),
        ],
        [
          const AiStreamChunk(
            textDelta: 'Placed your attached photo into the design!',
            isDone: true,
          ),
        ],
      ]);

      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        providerBuilder: () async => (
          provider: fakeProvider,
          config: const AiProviderConfig(allowImagePreview: false),
          apiKey: '',
        ),
      );
      addTearDown(agent.dispose);

      await agent.sendMessage(
        'Place my product photo in the center',
        attachments: [
          AiChatAttachment(
            id: 'att_1',
            localPath: dummyPhoto.path,
            role: AiAttachmentRole.asset,
            label: 'Product',
          ),
        ],
      );

      final layers = container.read(editorProvider).layers;
      expect(layers.length, 1);
      expect(layers.first.name, 'User Product');
      expect(layers.first.imagePath, dummyPhoto.path);
      expect(layers.first.cornerRadius, 24.0);
    });

    test('build_pro_design arranges multiple photos cleanly with frames and non-overlapping slots', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final editor = container.read(editorProvider.notifier);
      editor.startBlank(width: 1080, height: 1528);

      final p1 = File('${tempDir.path}/p1.png');
      final p2 = File('${tempDir.path}/p2.png');
      final p3 = File('${tempDir.path}/p3.png');
      final p4 = File('${tempDir.path}/p4.png');
      for (final f in [p1, p2, p3, p4]) {
        await f.writeAsBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      }

      final fakeProvider = FakeAiProvider([
        [
          const AiStreamChunk(
            toolCalls: [
              AiToolCall(
                id: 'pro_1',
                name: 'build_pro_design',
                arguments: {
                  'clearExisting': true,
                  'background': {'type': 'solid', 'color': '#F7F1E5'},
                  'photoLayout': {
                    'style': 'polaroid_scatter',
                    'frameStyle': 'polaroid',
                    'topReserve': 0.18,
                    'bottomReserve': 0.14,
                  },
                  'texts': [
                    {
                      'text': 'أجمل ذكرياتنا معاً',
                      'x': 0.5,
                      'y': 0.09,
                      'role': 'title',
                      'color': '#3A1F1D',
                    },
                  ],
                },
              ),
            ],
            isDone: true,
          ),
        ],
        [
          const AiStreamChunk(
            textDelta: 'Built a clean Polaroid memory board!',
            isDone: true,
          ),
        ],
      ]);

      final agent = AgentController(
        editor: editor,
        registry: ToolRegistry(),
        persistHistory: false,
        stepVisualDelay: Duration.zero,
        providerBuilder: () async => (
          provider: fakeProvider,
          config: const AiProviderConfig(allowImagePreview: false),
          apiKey: '',
        ),
      );
      addTearDown(agent.dispose);

      await agent.sendMessage(
        'Recreate this Polaroid reference with my 4 photos',
        attachments: [
          AiChatAttachment(id: 'att_1', localPath: p1.path, role: AiAttachmentRole.asset),
          AiChatAttachment(id: 'att_2', localPath: p2.path, role: AiAttachmentRole.asset),
          AiChatAttachment(id: 'att_3', localPath: p3.path, role: AiAttachmentRole.asset),
          AiChatAttachment(id: 'att_4', localPath: p4.path, role: AiAttachmentRole.asset),
        ],
      );

      final st = container.read(editorProvider);
      expect(st.background.solidColor, 0xFFF7F1E5);
      final photoLayers = st.layers.where((l) => l.type.name == 'image').toList();
      final textLayers = st.layers.where((l) => l.type.name == 'text').toList();
      final frameCards = st.layers.where((l) => l.name == 'Polaroid Frame').toList();
      expect(photoLayers.length, 4);
      expect(frameCards.length, 4);
      expect(textLayers.length, 1);
      expect(textLayers.first.y, closeTo(0.09, 0.001));
      // Every photo stays cleanly below the top title reserve!
      for (final p in photoLayers) {
        expect(p.y, greaterThan(0.20));
        expect(p.width, greaterThan(60));
        expect(p.width, lessThan(200));
      }
    });

    test(
      'build_pro_design preserves existing layers by default and requires confirmation when canvas already has layers',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'ExistingDesign', width: 1080, height: 1080);
        final registry = ToolRegistry();

        // Empty canvas -> non-destructive
        expect(
          registry.isDestructiveFor(
            'build_pro_design',
            args: {'clearExisting': true},
            state: container.read(editorProvider),
          ),
          isFalse,
        );

        // Add an existing user layer
        editor.addTextLayer(text: 'عنوان المستخدم الأصلي');
        final populatedState = container.read(editorProvider);
        expect(populatedState.layers.length, 1);

        // On a populated canvas, clearing or rebuilding layout requires confirmation!
        expect(
          registry.isDestructiveFor(
            'build_pro_design',
            args: {'clearExisting': true},
            state: populatedState,
          ),
          isTrue,
        );
        expect(
          registry.isDestructiveFor(
            'build_pro_design',
            args: {
              'photoLayout': {'style': 'grid'},
            },
            state: populatedState,
          ),
          isTrue,
        );

        // And when clearExisting is omitted (default false), existing layers are preserved!
        final res = await registry.execute(
          const AiToolCall(
            id: 'b_keep',
            name: 'build_pro_design',
            arguments: {
              'background': {'type': 'solid', 'color': '#101828'},
            },
          ),
          ToolExecutionContext(editor: editor),
        );
        expect(res.success, isTrue);
        expect(
          container.read(editorProvider).layers.any((l) => l.text == 'عنوان المستخدم الأصلي'),
          isTrue,
        );
      },
    );

    test('sanitizeModelText strips leaked sylthought and thought tags cleanly', () {
      expect(
        AgentController.sanitizeModelText('sylthought تم تعديل اللون بنجاح!'),
        'تم تعديل اللون بنجاح!',
      );
      expect(
        AgentController.sanitizeModelText('<thought>internal</thought> Done!'),
        'Done!',
      );
      expect(
        AgentController.sanitizeModelText('تم الحفظ'),
        'تم الحفظ',
      );
    });

    test(
      'analyze_reference_image samples exact dimensions, hex background color, and search_fonts matches Arabic Ruqaa/Kufi styles',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'RefTest', width: 1080, height: 1080);
        final registry = ToolRegistry();

        // Create a synthetic warm-cream portrait reference PNG (#F4E8D1)
        final refImg = img.Image(width: 120, height: 160);
        img.fill(refImg, color: img.ColorRgb8(0xF4, 0xE8, 0xD1));
        final refFile = File('${tempDir.path}/ref_cream.png');
        await refFile.writeAsBytes(img.encodePng(refImg));

        final ctx = ToolExecutionContext(
          editor: editor,
          attachments: [
            AiChatAttachment(
              id: 'ref_1',
              localPath: refFile.path,
              role: AiAttachmentRole.reference,
              width: 120,
              height: 160,
            ),
          ],
        );

        final analyzeRes = await registry.execute(
          const AiToolCall(
            id: 'a1',
            name: 'analyze_reference_image',
            arguments: {},
          ),
          ctx,
        );
        expect(analyzeRes.success, isTrue);
        expect(analyzeRes.data['width'], 120);
        expect(analyzeRes.data['height'], 160);
        expect(analyzeRes.data['edgeBackgroundHex'], '#F4E8D1');
        expect(analyzeRes.data['recommendedBackgroundType'], 'solid');

        final fontRes = await registry.execute(
          const AiToolCall(
            id: 'f1',
            name: 'search_fonts',
            arguments: {'style': 'ruqaa', 'arabicOnly': true},
          ),
          ctx,
        );
        expect(fontRes.success, isTrue);
        final fonts = fontRes.data['fonts'] as List;
        expect(
          fonts.any((f) => (f as Map)['fontFamily'] == 'Aref Ruqaa'),
          isTrue,
        );
      },
    );

    test(
      'computeLayoutDiagnostics accurately detects overlapping layers and clears when separated',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'CollisionTest', width: 1080, height: 1520);

        final banner = editor.addTextLayer(text: 'عيناها سبحان من خلقها جميلاً');
        editor.updateLayer(
          banner.id,
          (l) => l.copyWith(x: 0.5, y: 0.90, width: 320, height: 60),
          commit: true,
        );
        final heart = editor.addTextLayer(text: '❤️');
        editor.updateLayer(
          heart.id,
          (l) => l.copyWith(x: 0.90, y: 0.90, width: 45, height: 45),
          commit: true,
        );

        final before = EditorStateSerializer.computeLayoutDiagnostics(
          container.read(editorProvider),
        );
        expect(before['status'], 'ISSUES_FOUND');
        expect(before['overlappingCount'], greaterThan(0));

        // Shrink banner cleanly so it no longer collides with the corner heart
        editor.updateLayer(
          banner.id,
          (l) => l.copyWith(width: 210),
          commit: true,
        );
        final after = EditorStateSerializer.computeLayoutDiagnostics(
          container.read(editorProvider),
        );
        expect(after['status'], 'CLEAN');
        expect(after['overlappingCount'], 0);
      },
    );

    test(
      'WardaFreeAiProvider works out-of-the-box with zero API key for compound Arabic design commands',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'FreeTest', width: 1080, height: 1080);

        final agent = AgentController(
          editor: editor,
          registry: ToolRegistry(),
          persistHistory: false,
          stepVisualDelay: Duration.zero,
          providerBuilder: () async => (
            provider: WardaFreeAiProvider(enableCloudFreeLlm: false),
            config: const AiProviderConfig(
              providerKind: AiProviderKind.custom,
              modelName: WardaFreeAiProvider.builtInModelId,
              baseUrl: WardaFreeAiProvider.builtInEndpoint,
              allowImagePreview: false,
            ),
            apiKey: '',
          ),
        );
        addTearDown(agent.dispose);

        await agent.sendMessage(
          'خلي الخلفية كحلي وضيف عنوان "عروض الصيف" باللون الذهبي فوق وطبّق فلتر سينمائي',
          isAr: true,
        );

        final st = container.read(editorProvider);
        expect(st.background.solidColor, 0xFF0F172A);
        expect(st.activeFilterId, isNot('none'));
        final textLayers = st.layers.where((l) => l.type.name == 'text').toList();
        expect(textLayers.length, 1);
        expect(textLayers.first.text, 'عروض الصيف');
        expect(textLayers.first.color, 0xFFEAB308);
        expect(textLayers.first.y, lessThan(0.25));
      },
    );

    test(
      'AgentController reports an explicit error instead of falsely claiming success when a provider returns an empty response with zero tool calls',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'EmptyReplyTest', width: 1080, height: 1080);

        final emptyProvider = FakeAiProvider([
          [const AiStreamChunk(textDelta: '', toolCalls: [], isDone: true)],
        ]);

        final agent = AgentController(
          editor: editor,
          registry: ToolRegistry(),
          persistHistory: false,
          stepVisualDelay: Duration.zero,
          providerBuilder: () async => (
            provider: emptyProvider,
            config: const AiProviderConfig(allowImagePreview: false),
            apiKey: 'test',
          ),
        );
        addTearDown(agent.dispose);

        await agent.sendMessage('غيّر الخلفية', isAr: true);
        expect(agent.state.lastErrorKind, AiErrorKind.invalidResponse);
        expect(agent.state.messages.last.isError, isTrue);
        expect(agent.state.messages.last.content.contains('تم تنفيذ المطلوب'), isFalse);
      },
    );

    test(
      'WardaFreeAiProvider & clone_reference_design_1to1 clone a reference collage 1:1 (even if attached as asset with clone request) and do not re-clone on follow-up edits',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final editor = container.read(editorProvider.notifier);
        editor.startBlank(name: 'Clone1to1Test', width: 1080, height: 1080);

        // Generate a synthetic starry dark collage with 2 crisp white-bordered photo cards
        final tmpDir = await Directory.systemTemp.createTemp('warda_clone_test_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));
        final canvas = img.Image(width: 400, height: 560);
        img.fill(canvas, color: img.ColorRgb8(10, 12, 22));
        img.fillRect(
          canvas,
          x1: 36,
          y1: 60,
          x2: 184,
          y2: 240,
          color: img.ColorRgb8(240, 235, 225),
        );
        img.fillRect(
          canvas,
          x1: 216,
          y1: 280,
          x2: 364,
          y2: 470,
          color: img.ColorRgb8(230, 220, 210),
        );
        final refFile = File('${tmpDir.path}/ref_collage.png')
          ..writeAsBytesSync(img.encodePng(canvas));

        final agent = AgentController(
          editor: editor,
          registry: ToolRegistry(),
          persistHistory: false,
          stepVisualDelay: Duration.zero,
          providerBuilder: () async => (
            provider: WardaFreeAiProvider(enableCloudFreeLlm: false),
            config: const AiProviderConfig(
              providerKind: AiProviderKind.custom,
              modelName: WardaFreeAiProvider.builtInModelId,
              baseUrl: WardaFreeAiProvider.builtInEndpoint,
              allowImagePreview: false,
              confirmDestructive: false,
            ),
            apiKey: '',
          ),
        );
        addTearDown(agent.dispose);

        // Even when user accidentally attaches the image as `asset` and says "صمم زي الصورة دي",
        // AgentController + WardaFreeAiProvider automatically route to clone_reference_design_1to1!
        await agent.sendMessage(
          'صمم زي الصورة دي بالظبط',
          isAr: true,
          attachments: [
            AiChatAttachment(
              id: 'att_ref_1',
              localPath: refFile.path,
              role: AiAttachmentRole.asset,
              width: 400,
              height: 560,
            ),
          ],
        );

        final clonedState = container.read(editorProvider);
        expect(clonedState.layers.where((l) => l.isCollageCell).length, greaterThanOrEqualTo(2));
        expect(clonedState.canvasHeight, greaterThan(clonedState.canvasWidth));

        // Follow-up targeted edit in the SAME chat must NOT re-trigger clone_reference_design_1to1!
        final countBeforeFollowUp = clonedState.layers.length;
        await agent.sendMessage('غيّر الخلفية لكحلي', isAr: true);
        final afterFollowUp = container.read(editorProvider);
        expect(afterFollowUp.layers.length, countBeforeFollowUp);
        expect(afterFollowUp.background.solidColor, 0xFF0F172A);
      },
    );
  });
}
