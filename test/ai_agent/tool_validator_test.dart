import 'package:flutter_test/flutter_test.dart';
import 'package:pixora/features/ai_agent/tools/tool_registry.dart';
import 'package:pixora/features/ai_agent/tools/tool_validator.dart';
import 'package:pixora/features/editor/models/editor_layer.dart';
import 'package:pixora/features/editor/models/editor_state.dart';

void main() {
  late ToolRegistry registry;
  late EditorState baseState;

  setUp(() {
    registry = ToolRegistry();
    baseState = const EditorState(
      projectId: 'proj_test_1',
      canvasWidth: 1080,
      canvasHeight: 1080,
      layers: [
        EditorLayer(
          id: 'layer_text_1',
          name: 'Headline',
          type: LayerType.text,
          text: 'Hello',
        ),
        EditorLayer(
          id: 'layer_locked',
          name: 'Locked Logo',
          type: LayerType.shape,
          locked: true,
        ),
      ],
    );
  });

  group('ToolValidator', () {
    test('accepts valid add_text arguments', () {
      final spec = registry.find('add_text')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {
          'text': 'Summer Sale',
          'x': 0.5,
          'y': 0.14,
          'fontSize': 48,
          'fontWeight': 900,
          'color': '#FFD700',
          'hasShadow': true,
          'alignment': 'center',
        },
        editorState: baseState,
      );
      expect(res.isValid, isTrue);
      expect(res.error, isNull);
    });

    test('rejects missing required fields', () {
      final spec = registry.find('set_canvas_size')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'width': 1080},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('height'));
    });

    test('rejects out-of-range numeric arguments', () {
      final spec = registry.find('set_opacity')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'layerId': 'layer_text_1', 'opacity': 1.5},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('<= 1.0'));
    });

    test('rejects wrong argument types', () {
      final spec = registry.find('set_canvas_size')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'width': 'wide', 'height': 1920},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('integer'));
    });

    test('rejects invalid enum values', () {
      final spec = registry.find('set_alignment')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'layerId': 'layer_text_1', 'alignment': 'justify_all'},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('one of'));
    });

    test('rejects invalid hex color format', () {
      final spec = registry.find('set_color')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'layerId': 'layer_text_1', 'color': 'not-a-color'},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('hex color'));
    });

    test('rejects unknown layerId with helpful error', () {
      final spec = registry.find('move')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'layerId': 'does_not_exist', 'x': 0.5, 'y': 0.5},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('does not exist'));
      expect(res.error, contains('layer_text_1'));
    });

    test('rejects mutating a locked layer unless calling lock()', () {
      final moveSpec = registry.find('move')!.spec;
      final moveRes = ToolValidator.validate(
        spec: moveSpec,
        args: {'layerId': 'layer_locked', 'x': 0.3, 'y': 0.3},
        editorState: baseState,
      );
      expect(moveRes.isValid, isFalse);
      expect(moveRes.error, contains('locked'));

      final lockSpec = registry.find('lock')!.spec;
      final unlockRes = ToolValidator.validate(
        spec: lockSpec,
        args: {'layerId': 'layer_locked', 'locked': false},
        editorState: baseState,
      );
      expect(unlockRes.isValid, isTrue);
    });

    test('rejects malformed raw JSON payload', () {
      final spec = registry.find('add_text')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: {'_raw': '{broken json'},
        editorState: baseState,
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('Invalid JSON'));
    });

    test('validates zero-argument tools like list_layers safely', () {
      final spec = registry.find('list_layers')!.spec;
      final res = ToolValidator.validate(
        spec: spec,
        args: const {},
        editorState: baseState,
      );
      expect(res.isValid, isTrue);
      expect(res.error, isNull);
    });

    test('validates creative studio tools (attachments, Picsart, Pinterest, custom sticker)', () {
      expect(
        ToolValidator.validate(
          spec: registry.find('place_attached_image')!.spec,
          args: {'attachmentId': 'att_1', 'x': 0.5, 'y': 0.5, 'width': 0.6},
          editorState: baseState,
        ).isValid,
        isTrue,
      );
      expect(
        ToolValidator.validate(
          spec: registry.find('search_picsart')!.spec,
          args: {'query': 'عبارات عربية', 'limit': 6},
          editorState: baseState,
        ).isValid,
        isTrue,
      );
      expect(
        ToolValidator.validate(
          spec: registry.find('search_pinterest')!.spec,
          args: {'query': 'luxury gold background'},
          editorState: baseState,
        ).isValid,
        isTrue,
      );
      expect(
        ToolValidator.validate(
          spec: registry.find('create_custom_sticker')!.spec,
          args: {
            'name': 'Sale Badge',
            'elements': [
              {'type': 'burst', 'fillColor': '#FFD700'},
              {'type': 'text', 'text': '50%', 'fillColor': '#000000'},
            ],
          },
          editorState: baseState,
        ).isValid,
        isTrue,
      );
    });

    test('parseHexColor handles 3, 6, and 8 digit hex strings', () {
      expect(ToolValidator.parseHexColor('#FFF'), 0xFFFFFFFF);
      expect(ToolValidator.parseHexColor('#FFD700'), 0xFFFFD700);
      expect(ToolValidator.parseHexColor('#80FF00AA'), 0x80FF00AA);
      expect(ToolValidator.parseHexColor('invalid'), isNull);
    });
  });
}
