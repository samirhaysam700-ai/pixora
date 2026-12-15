import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_state.dart';
import '../providers/ai_provider.dart';

class ToolValidationResult {
  final bool isValid;
  final String? error;

  const ToolValidationResult.ok()
      : isValid = true,
        error = null;

  const ToolValidationResult.fail(this.error) : isValid = false;
}

/// Validates AI tool call arguments (types, ranges, enums, hex colors, and
/// live layer IDs) BEFORE executing any editor command so the model receives
/// actionable error messages and can self-correct.
class ToolValidator {
  ToolValidator._();

  static final RegExp _hexColorRe = RegExp(
    r'^(?:#|0x)?([0-9a-fA-F]{6}|[0-9a-fA-F]{8}|[0-9a-fA-F]{3})$',
  );

  /// Parses `#RGB`, `#RRGGBB`, `#AARRGGBB`, or `0xAARRGGBB` into ARGB int.
  static int? parseHexColor(dynamic value) {
    if (value is int) {
      return value <= 0xFFFFFF ? (0xFF000000 | value) : value;
    }
    if (value is! String) return null;
    final trimmed = value.trim();
    final match = _hexColorRe.firstMatch(trimmed);
    if (match == null) return null;
    var hex = match.group(1)!;
    if (hex.length == 3) {
      hex = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
    }
    if (hex.length == 6) {
      hex = 'FF$hex';
    }
    return int.tryParse(hex, radix: 16);
  }

  static ToolValidationResult validate({
    required AiToolSpec spec,
    required Map<String, dynamic> args,
    required EditorState editorState,
  }) {
    if (args.containsKey('_raw')) {
      return ToolValidationResult.fail(
        'Invalid JSON arguments for tool "${spec.name}". Please return valid JSON matching the schema.',
      );
    }

    final schema = spec.parameters;
    final rawProps = schema['properties'];
    final props = rawProps is Map ? rawProps : const <String, dynamic>{};
    final rawReq = schema['required'];
    final requiredFields = rawReq is List
        ? rawReq.map((e) => e.toString()).toList()
        : const <String>[];

    // 1. Check required keys
    for (final req in requiredFields) {
      if (!args.containsKey(req) || args[req] == null) {
        return ToolValidationResult.fail(
          'Missing required argument "$req" for tool "${spec.name}".',
        );
      }
    }

    // 2. Validate each provided argument against JSON Schema property
    for (final entry in args.entries) {
      final key = entry.key;
      final val = entry.value;
      if (val == null) continue;

      final propSchema = props[key];
      if (propSchema is! Map) {
        // Ignore harmless unknown optional keys rather than crashing, unless strict
        continue;
      }

      final err = _validateValue(key, val, propSchema);
      if (err != null) {
        return ToolValidationResult.fail('Argument "$key" in "${spec.name}": $err');
      }

      // 3. Semantic check for hex color fields
      if (propSchema['format'] == 'hex-color' ||
          key == 'color' ||
          key == 'strokeColor' ||
          key == 'backgroundColor' ||
          key == 'darkColor' ||
          key == 'lightColor' ||
          key == 'effectColor') {
        if (val is String && parseHexColor(val) == null) {
          return ToolValidationResult.fail(
            'Argument "$key" must be a valid hex color like "#FFD700" or "#FF1A0B3B" (got "$val").',
          );
        }
      }
      if ((key == 'gradientColors' || key == 'colors') && val is List) {
        if (val.length < 2) {
          return ToolValidationResult.fail(
            'Argument "$key" must contain at least 2 hex colors.',
          );
        }
        for (final item in val) {
          if (parseHexColor(item) == null) {
            return ToolValidationResult.fail(
              'Argument "$key" contains an invalid hex color "$item". Use "#RRGGBB".',
            );
          }
        }
      }
    }

    // 4. Semantic layerId / layerIds existence checks against live EditorState
    if (args.containsKey('layerId') && args['layerId'] is String) {
      final targetId = (args['layerId'] as String).trim();
      if (targetId.isNotEmpty) {
        final found = _findLayer(editorState, targetId);
        if (found == null) {
          final existing = editorState.layers.map((l) => '${l.id} (${l.name})').join(', ');
          return ToolValidationResult.fail(
            'Layer "$targetId" does not exist. Available layers: ${existing.isEmpty ? "none" : existing}.',
          );
        }
        if (found.locked &&
            spec.name != 'lock' &&
            spec.name != 'select_layer' &&
            spec.name != 'list_layers' &&
            spec.name != 'duplicate') {
          return ToolValidationResult.fail(
            'Layer "$targetId" (${found.name}) is locked. Call lock(layerId: "$targetId", locked: false) first.',
          );
        }
      }
    }

    if (args.containsKey('layerIds') && args['layerIds'] is List) {
      final ids = (args['layerIds'] as List).cast<String>();
      for (final id in ids) {
        if (_findLayer(editorState, id) == null) {
          return ToolValidationResult.fail(
            'Layer "$id" in "layerIds" does not exist in the current canvas.',
          );
        }
      }
    }

    return const ToolValidationResult.ok();
  }

  static EditorLayer? _findLayer(EditorState state, String id) {
    for (final l in state.layers) {
      if (l.id == id) return l;
    }
    return null;
  }

  static String? _validateValue(
    String key,
    dynamic val,
    Map<dynamic, dynamic> schema,
  ) {
    final type = schema['type'] as String?;

    if (type == 'string') {
      if (val is! String) return 'expected string, got ${val.runtimeType}.';
      final enumList = schema['enum'] as List?;
      if (enumList != null && !enumList.contains(val)) {
        return 'must be one of [${enumList.join(', ')}], got "$val".';
      }
      final minLen = (schema['minLength'] as num?)?.toInt();
      if (minLen != null && val.length < minLen) {
        return 'length must be >= $minLen.';
      }
    } else if (type == 'number' || type == 'integer') {
      if (val is! num) return 'expected $type, got ${val.runtimeType}.';
      if (type == 'integer' && val != val.roundToDouble()) {
        return 'expected integer, got $val.';
      }
      final min = schema['minimum'] as num?;
      final max = schema['maximum'] as num?;
      if (min != null && val < min) return 'must be >= $min (got $val).';
      if (max != null && val > max) return 'must be <= $max (got $val).';
    } else if (type == 'boolean') {
      if (val is! bool) return 'expected boolean, got ${val.runtimeType}.';
    } else if (type == 'array') {
      if (val is! List) return 'expected array, got ${val.runtimeType}.';
      final minItems = (schema['minItems'] as num?)?.toInt();
      final maxItems = (schema['maxItems'] as num?)?.toInt();
      if (minItems != null && val.length < minItems) {
        return 'must have at least $minItems items.';
      }
      if (maxItems != null && val.length > maxItems) {
        return 'must have at most $maxItems items.';
      }
      final itemSchema = schema['items'];
      if (itemSchema is Map) {
        for (int i = 0; i < val.length; i++) {
          final itemErr = _validateValue('$key[$i]', val[i], itemSchema);
          if (itemErr != null) return 'item $i: $itemErr';
        }
      }
    } else if (type == 'object') {
      if (val is! Map) return 'expected object, got ${val.runtimeType}.';
    }

    return null;
  }
}
