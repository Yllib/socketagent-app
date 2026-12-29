import 'package:app/platform/app_platform.dart';
import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../models/agent_backend.dart';
import '../models/context_meter.dart';
import '../models/model_catalog.dart';
import '../models/project_board.dart' show StatusKind;
import '../screens/boards/board_style.dart';
import '../screens/boards/board_view.dart' show BoardScreen;
import '../services/board_store.dart';
import '../services/websocket_service.dart' show ConnectionStatus;
import '../util/format.dart';
import 'context_window_breakdown.dart' show ContextMeterBar;

/// The pieces of a chat header that the app window's chat and the XR side
/// chat windows share, so the two headers look and read the same.

/// A header's colors when a permission or fast mode tints it.
class PermTheme {
  final Color barColor;
  final Color textColor;
  const PermTheme(this.barColor, this.textColor);
}

/// Permission modes: value, label, description, icon.
typedef PermissionModeOption = (String, String, String, IconData);

const _permModes = <PermissionModeOption>[
  (
    'bypassPermissions',
    'Yolo',
    'Auto-approve, ask on safety checks',
    Icons.speed,
  ),
  ('superYolo', 'Super Yolo', 'Auto-approve everything', Icons.flash_on),
  (
    'auto',
    'Smart Auto',
    'AI classifier approves safe actions',
    Icons.smart_toy,
  ),
  (
    'acceptEdits',
    'Auto-Edit',
    'Auto-approve edits, ask for commands',
    Icons.edit,
  ),
  ('default', 'Ask', 'Ask before risky actions', Icons.shield_outlined),
  ('plan', 'Plan', 'Plan only, no execution', Icons.edit_note),
];

/// The modes a backend offers, in menu order.
List<PermissionModeOption> permissionModesForBackend(String? backend) {
  if (backend == 'codex') {
    return const [
      (
        'bypassPermissions',
        'Yolo',
        'Auto-approve except protected files',
        Icons.speed,
      ),
      ('superYolo', 'Super Yolo', 'Auto-approve everything', Icons.flash_on),
      (
        'default',
        'Ask',
        'Ask before commands and file changes',
        Icons.shield_outlined,
      ),
      ('plan', 'Read Only', 'No commands or file writes', Icons.visibility),
    ];
  }
  // Gemini has no Smart Auto classifier.
  if (backend == 'gemini') {
    return _permModes.where((mode) => mode.$1 != 'auto').toList();
  }
  return _permModes;
}

/// The mode to show for [mode]: backends without a mode show the one that
/// stands in for it.
String displayPermissionMode(String mode, String? backend) {
  if (backend == 'codex' && (mode == 'auto' || mode == 'acceptEdits')) {
    return 'default';
  }
  if (backend == 'gemini' && mode == 'auto') return 'default';
  return mode;
}

IconData permissionModeIcon(String mode) {
  for (final m in _permModes) {
    if (m.$1 == mode) return m.$4;
  }
  return Icons.speed;
}

String permissionModeLabel(String mode, {String? backend}) {
  for (final m in permissionModesForBackend(backend)) {
    if (m.$1 == mode) return m.$2;
  }
  return 'Yolo';
}

/// Header tint per permission mode: a deep bar with pale text in dark mode,
/// a pale bar with deep text in light mode. Yolo keeps the default theme.
PermTheme? permissionModeTheme(String mode, {required bool dark}) =>
    switch (mode) {
      'plan' =>
        dark
            ? const PermTheme(Color(0xFF1A4D2E), Color(0xFFB8E6C8))
            : const PermTheme(Color(0xFFD6F0DE), Color(0xFF14532D)),
      'auto' =>
        dark
            ? const PermTheme(Color(0xFF1A3D4D), Color(0xFFA0D5E6))
            : const PermTheme(Color(0xFFD5EBF2), Color(0xFF134E5E)),
      'acceptEdits' =>
        dark
            ? const PermTheme(Color(0xFF4D3D1A), Color(0xFFE6D5A0))
            : const PermTheme(Color(0xFFF3E8C6), Color(0xFF5C4813)),
      'default' =>
        dark
            ? const PermTheme(Color(0xFF4D2A1A), Color(0xFFE6C0A0))
            : const PermTheme(Color(0xFFF3DCCB), Color(0xFF5C2E14)),
      'superYolo' =>
        dark
            ? const PermTheme(Color(0xFF4D1A3A), Color(0xFFE6A0C8))
            : const PermTheme(Color(0xFFF3D2E4), Color(0xFF5C1A42)),
      _ => null,
    };

PermTheme fastModeTheme({required bool dark}) => dark
    ? const PermTheme(Color(0xFF641E1E), Color(0xFFFFC9C9))
    : const PermTheme(Color(0xFFF8D7D7), Color(0xFF7A1F1F));

String effortLabel(String effort) => switch (effort) {
  'minimal' => 'Minimal',
  'xhigh' => 'XHigh',
  'ultra' => 'Ultra',
  '' => 'Default',
  _ => effort[0].toUpperCase() + effort.substring(1),
};

/// The effort label's color: high in the accent, low cool, the top levels
/// warm.
Color effortColor(BuildContext context, String effort, {bool off = false}) {
  final scheme = Theme.of(context).colorScheme;
  if (off) return scheme.onSurfaceVariant;
  return switch (effort) {
    'minimal' || 'medium' => scheme.onSurfaceVariant,
    'low' => context.palette.shade(Colors.blue, 300),
    'max' || 'xhigh' || 'ultra' => context.palette.shade(Colors.orange, 300),
    _ => scheme.primary,
  };
}

/// A short name for a model ID, as "Sonnet 4.5" for "claude-sonnet-4-5".
String shortModelName(String modelId) {
  var s = modelId.replaceFirst(RegExp(r'^claude-'), '');
  s = s.replaceFirst(RegExp(r'-\d{8}$'), '');
  if (s.startsWith('gpt-')) {
    final [version, ...words] = s.substring(4).split('-');
    return [
      'GPT-$version',
      for (final word in words)
        if (word.isNotEmpty) word[0].toUpperCase() + word.substring(1),
    ].join(' ');
  }
  final match = RegExp(r'^(\w+)-(\d+)-(\d+)').firstMatch(s);
  if (match != null) {
    final family = match.group(1)!;
    return '${family[0].toUpperCase()}${family.substring(1)} '
        '${match.group(2)}.${match.group(3)}';
  }
  if (s.isNotEmpty) return s[0].toUpperCase() + s.substring(1);
  return modelId;
}

/// A model entry's display name, else a short name for [value].
String modelEntryName(Map<String, dynamic> model, String value) {
  final displayName = model['displayName'] ?? model['label'] ?? model['name'];
  final text = displayName?.toString().trim() ?? '';
  return text.isNotEmpty ? text : shortModelName(value);
}

/// [modelId]'s name from [models] when listed, else a short name.
String modelDisplayName(List<Map<String, dynamic>> models, String modelId) {
  for (final model in models) {
    final value = (model['value'] ?? model['id'] ?? '').toString();
    if (value == modelId) return modelEntryName(model, modelId);
  }
  return shortModelName(modelId);
}

/// The header's foreground, so its controls follow a permission or fast
/// mode tint like the rest of the header.
Color headerControlColor(BuildContext context) =>
    Theme.of(context).appBarTheme.foregroundColor ??
    Theme.of(context).colorScheme.onSurface;

/// One control on the header's third line: plain text, an optional color,
/// and a dropdown arrow when tapping opens a menu.
class HeaderControl extends StatelessWidget {
  const HeaderControl(
    this.label, {
    super.key,
    this.color,
    this.dropdown = false,
    this.active = false,
    this.leading,
    this.maxWidth = double.infinity,
  });

  final String label;
  final Color? color;
  final bool dropdown;
  final bool active;
  final Widget? leading;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final textColor =
        color ??
        (active
            ? Theme.of(context).colorScheme.primary
            : headerControlColor(context).withAlpha(200));
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 4)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
            if (dropdown)
              Icon(
                Icons.arrow_drop_down,
                size: 16,
                color: textColor.withAlpha(160),
              ),
          ],
        ),
      ),
    );
  }
}

/// The dot between the third line's controls.
class HeaderDot extends StatelessWidget {
  const HeaderDot({super.key});

  @override
  Widget build(BuildContext context) => Text(
    ' · ',
    style: TextStyle(
      fontSize: 12,
      color: headerControlColor(context).withAlpha(120),
    ),
  );
}

/// The third line's controls with dots between, scaled down as one unit
/// when the bar is narrow.
class HeaderControlsLine extends StatelessWidget {
  const HeaderControlsLine({super.key, required this.controls});

  final List<Widget> controls;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, control) in controls.indexed) ...[
            if (index > 0) const HeaderDot(),
            control,
          ],
        ],
      ),
    ),
  );
}

/// The "More" control that opens session details.
class HeaderMoreControl extends StatelessWidget {
  const HeaderMoreControl({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Session details',
    child: InkWell(
      onTap: onTap,
      child: HeaderControl(
        'More',
        leading: Icon(
          Icons.more_horiz,
          size: 14,
          color: headerControlColor(context).withAlpha(200),
        ),
      ),
    ),
  );
}

/// The context meter's color: red near the limit, orange on the way.
Color contextMeterColor(BuildContext context, ContextMeter meter) =>
    meter.fill >= 0.9
    ? context.palette.shade(Colors.red, 300)
    : meter.fill >= 0.7
    ? context.palette.shade(Colors.orange, 300)
    : Theme.of(context).colorScheme.onSurface.withAlpha(215);

/// The header's context meter: how close the session is to compacting,
/// with the numbers under it. Tapping it runs [onTap].
class ContextMeterIndicator extends StatelessWidget {
  const ContextMeterIndicator({super.key, required this.meter, this.onTap});

  final ContextMeter? meter;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final meter = this.meter;
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(150);
    final color = meter == null ? muted : contextMeterColor(context, meter);
    final percent = meter == null ? null : (meter.fill * 100).round();
    final detail = AppPlatform.isWindows
        ? 'Click for details'
        : 'Tap for details';
    return Tooltip(
      message: meter == null
          ? 'Context details'
          : meter.compactAt != null
          ? 'Context: $percent% of the way to compaction'
          : 'Context: $percent% full',
      child: InkWell(
        key: const ValueKey('session-header-usage'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (meter != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$percent%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ContextMeterBar(meter: meter, color: color),
                    ],
                  ),
                const SizedBox(height: 3),
                Text(
                  meter == null
                      ? detail
                      : '${formatCompactCount(meter.usedTokens)} / '
                            '${formatCompactCount(meter.limit)}',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
                if (meter != null)
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: muted.withAlpha(110),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the board of the chat's project, as a full-height button just
/// left of the context meter. Shows how many cards wait on the user, in
/// that status's color. Nothing shows when the project has no board.
class BoardHeaderButton extends StatelessWidget {
  const BoardHeaderButton({
    super.key,
    required this.projectId,
    required this.chatId,
  });

  final String? projectId;
  final String? chatId;

  @override
  Widget build(BuildContext context) {
    final projectId = this.projectId;
    if (projectId == null) return const SizedBox.shrink();
    // Board changes don't notify the chat provider, so the button listens.
    return ListenableBuilder(
      listenable: BoardStore.shared,
      builder: (context, _) {
        if (BoardStore.shared.board(projectId) == null) {
          return const SizedBox.shrink();
        }
        final needsYou = BoardStore.shared.needsYouCount(projectId);
        final color = needsYou > 0
            ? StatusKind.user.color(context.palette)
            : headerControlColor(context).withAlpha(220);
        return Tooltip(
          message: needsYou > 0
              ? "Project board: $needsYou need${needsYou == 1 ? 's' : ''} you"
              : 'Project board',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: InkWell(
              key: const Key('header-board'),
              onTap: () => BoardScreen.open(context, projectId, chatId: chatId),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 46,
                constraints: const BoxConstraints(minWidth: 54),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: color.withAlpha(110)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.view_kanban_outlined,
                          size: 20,
                          color: color,
                        ),
                        if (needsYou > 0) ...[
                          const SizedBox(width: 4),
                          Text(
                            '$needsYou',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Board',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The connection dot at the header's right end.
class ConnectionDot extends StatelessWidget {
  const ConnectionDot({super.key, required this.status});

  final ConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    final (color, tooltip) = switch (status) {
      ConnectionStatus.connected => (context.palette.success, 'Connected'),
      ConnectionStatus.connecting => (context.palette.warning, 'Connecting...'),
      ConnectionStatus.disconnected => (Colors.grey, 'Disconnected'),
      ConnectionStatus.error => (context.palette.danger, 'Connection error'),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// A check mark for the selected menu item, or the room it takes.
Widget _menuCheck(BuildContext context, bool selected) => selected
    ? Icon(Icons.check, size: 16, color: Theme.of(context).colorScheme.primary)
    : const SizedBox(width: 16);

/// A choice in the model menu: a model of the chat's own harness, or with
/// [backend] set, a move to that harness on [model] (null for its default).
typedef ModelPick = ({String? backend, String? model});

PopupMenuItem<ModelPick> _modelItem(
  BuildContext context,
  ModelPick pick,
  String name, {
  String? description,
  bool selected = false,
  bool enabled = true,
}) => PopupMenuItem(
  value: pick,
  height: 36,
  enabled: enabled,
  padding: const EdgeInsets.symmetric(horizontal: 12),
  child: Row(
    children: [
      _menuCheck(context, selected),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              name,
              style: TextStyle(
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            if (description != null && description.isNotEmpty)
              Text(
                description,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              ),
          ],
        ),
      ),
    ],
  ),
);

/// The chat's own models: each one's name and description, the current one
/// checked.
List<PopupMenuItem<ModelPick>> _ownModelItems(
  BuildContext context,
  List<Map<String, dynamic>> models,
  String currentModel,
) => [
  for (final model in models)
    if ((model['value'] ?? model['id'] ?? '').toString() case final value)
      _modelItem(
        context,
        (backend: null, model: value),
        modelEntryName(model, value),
        description: model['description'] is String
            ? model['description'] as String
            : null,
        selected: value == currentModel,
      ),
];

/// The model menu. A chat on a computer with one harness gets its models as
/// a plain list. With [otherHarnesses], each harness is a section named by
/// its company: the chat's own, [harness], starts open and the others
/// closed, and opening one closes the rest. Picking another harness's model
/// moves the chat there, which [canSwitch] allows.
List<PopupMenuEntry<ModelPick>> modelMenuItems(
  BuildContext context,
  List<Map<String, dynamic>> models,
  String currentModel, {
  String harness = 'claude',
  Map<String, List<ModelChoice>> otherHarnesses = const {},
  bool canSwitch = true,
}) => otherHarnesses.isEmpty
    ? _ownModelItems(context, models, currentModel)
    : [
        _HarnessSections(
          harness: harness,
          models: models,
          currentModel: currentModel,
          otherHarnesses: otherHarnesses,
          canSwitch: canSwitch,
        ),
      ];

/// The whole model menu as one entry, so a section can open and close
/// without the menu closing.
class _HarnessSections extends PopupMenuEntry<ModelPick> {
  const _HarnessSections({
    required this.harness,
    required this.models,
    required this.currentModel,
    required this.otherHarnesses,
    required this.canSwitch,
  });

  final String harness;
  final List<Map<String, dynamic>> models;
  final String currentModel;
  final Map<String, List<ModelChoice>> otherHarnesses;
  final bool canSwitch;

  static const _rowHeight = 36.0;

  @override
  double get height => _rowHeight * (otherHarnesses.length + 1);

  @override
  bool represents(ModelPick? value) => false;

  @override
  State<_HarnessSections> createState() => _HarnessSectionsState();
}

class _HarnessSectionsState extends State<_HarnessSections> {
  late String? _open = widget.harness;

  List<Widget> _items(String backend) {
    if (backend == widget.harness) {
      return _ownModelItems(context, widget.models, widget.currentModel);
    }
    final choices = widget.otherHarnesses[backend] ?? const [];
    return [
      // A harness whose models have not arrived still offers its default.
      if (choices.isEmpty)
        _modelItem(
          context,
          (backend: backend, model: null),
          'Default model',
          enabled: widget.canSwitch,
        ),
      for (final choice in choices)
        _modelItem(
          context,
          (backend: backend, model: choice.value),
          choice.label,
          enabled: widget.canSwitch,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final present = {widget.harness, ...widget.otherHarnesses.keys};
    // A fixed order, so the sections sit in the same place in every chat.
    final backends = [
      ...agentBackends.where(present.contains),
      ...present.where((backend) => !agentBackends.contains(backend)),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final backend in backends) ...[
          InkWell(
            onTap: () =>
                setState(() => _open = _open == backend ? null : backend),
            child: SizedBox(
              height: _HarnessSections._rowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(
                      _open == backend
                          ? Icons.expand_more
                          : Icons.chevron_right,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      backendVendor(backend),
                      style: TextStyle(
                        fontWeight: backend == widget.harness
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open == backend) ..._items(backend),
        ],
      ],
    );
  }
}

/// The value of the effort menu's "Thinking off" item.
const thinkingOffValue = 'thinking-off';
const thinkingOffLabel = 'Thinking off';

/// The effort menu. Claude sessions also get "Thinking off", the one
/// thinking setting that still matters on current models.
List<PopupMenuEntry<String>> effortMenuItems(
  BuildContext context, {
  required List<String> options,
  required String effort,
  required bool claude,
  required bool thinkingOff,
}) {
  PopupMenuItem<String> item(String value, String label, bool selected) =>
      PopupMenuItem(
        value: value,
        height: 36,
        child: Row(
          children: [
            _menuCheck(context, selected),
            const SizedBox(width: 8),
            Text(label),
          ],
        ),
      );
  return [
    for (final e in options)
      item(e, effortLabel(e), !thinkingOff && e == effort),
    if (claude) ...[
      const PopupMenuDivider(),
      item(thinkingOffValue, thinkingOffLabel, thinkingOff),
    ],
  ];
}

/// The permission mode menu for [backend], [displayMode] checked.
List<PopupMenuEntry<String>> permissionModeMenuItems(
  BuildContext context, {
  required String? backend,
  required String displayMode,
}) => [
  for (final entry in permissionModesForBackend(backend))
    PopupMenuItem(
      value: entry.$1,
      height: 36,
      child: Row(
        children: [
          _menuCheck(context, entry.$1 == displayMode),
          const SizedBox(width: 8),
          Icon(entry.$4, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(entry.$2),
                Text(
                  entry.$3,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withAlpha(128),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
];
