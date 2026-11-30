/// One readable line for a tool call, shown as a session's preview while the
/// agent works: "Editing chat_view.dart", "Searching the web for flutter
/// markdown". The server builds the same line for every session
/// (server/src/tool-preview.ts); keep the two in step.
String toolCallPreview(String rawName, Map<String, dynamic> input) {
  final name = rawName.replaceFirst(RegExp(r'^mcp__.+?__'), '');
  String text(String key) {
    final value = input[key];
    return value is String ? _firstLine(value) : '';
  }

  String file(String key) {
    final value = text(key).replaceAll('\\', '/');
    return value.isEmpty ? '' : value.split('/').last;
  }

  String described(String fallback) {
    final description = text('description');
    return description.isNotEmpty ? description : fallback;
  }

  switch (name) {
    case 'Bash' || 'PowerShell':
      return described(text('command'));
    case 'Read':
      return _labelled('Reading', file('file_path'));
    case 'Edit' || 'MultiEdit' || 'NotebookEdit':
      final target = file('file_path');
      return _labelled(
        'Editing',
        target.isNotEmpty ? target : file('notebook_path'),
      );
    case 'Write':
      return _labelled('Writing', file('file_path'));
    case 'Grep':
      return _labelled('Searching for', text('pattern'));
    case 'Glob':
      return _labelled('Finding files', text('pattern'));
    case 'WebSearch':
      return _labelled('Searching the web for', text('query'));
    case 'WebFetch':
      return _labelled('Reading', _host(text('url')));
    case 'Task' || 'Agent':
      return _labelled('Agent:', described(text('prompt')));
    case 'TodoWrite' || 'TaskCreate' || 'TaskUpdate':
      return 'Updating the task list';
    case 'Skill':
      return _labelled('Using', text('skill'));
  }
  final detail =
      ['action', 'title', 'file_path', 'query', 'url', 'prompt', 'description']
          .map(
            (key) => switch (key) {
              'file_path' => file(key),
              'url' => _host(text(key)),
              _ => text(key),
            },
          )
          .where((value) => value.isNotEmpty)
          .take(2)
          .join(' ');
  return _labelled(_humanize(name) + (detail.isEmpty ? '' : ':'), detail);
}

String _labelled(String label, String detail) =>
    detail.isEmpty ? label.replaceFirst(RegExp(r':$'), '') : '$label $detail';

String _firstLine(String value) =>
    value.trim().split('\n').first.replaceAll(RegExp(r'\s+'), ' ').trim();

String _host(String url) {
  if (url.isEmpty) return '';
  final host = Uri.tryParse(url)?.host ?? '';
  return host.isEmpty ? url : host;
}

/// "ProjectBoard" and "list_cards" become "Project board" and "List cards".
String _humanize(String name) {
  final words = name
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .split(RegExp(r'[\s_-]+'))
      .where((word) => word.isNotEmpty)
      .join(' ')
      .toLowerCase();
  return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
}
