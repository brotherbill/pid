import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../pid_controller.dart';
import '../settings_repository.dart';

String formatSettingsPath(
  String path, {
  required bool isDirectory,
  required bool isWindows,
}) {
  if (path.isEmpty) {
    return path;
  }
  final p.Context context = isWindows ? p.windows : p.posix;
  final String normalized = context.normalize(path);
  final String separator = context.separator;
  if (!isDirectory || normalized == separator) {
    return normalized;
  }
  var withoutTrailing = normalized;
  while (withoutTrailing.length > 1 && withoutTrailing.endsWith(separator)) {
    withoutTrailing = withoutTrailing.substring(
      0,
      withoutTrailing.length - 1,
    );
  }
  return '$withoutTrailing$separator';
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({required this.controller, super.key});

  final PidController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const double _arrowScrollDistance = 48;

  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  PidController get controller => widget.controller;

  bool get _editableHasFocus {
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    return focusContext?.widget is EditableText ||
        focusContext?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        _editableHasFocus) {
      return KeyEventResult.ignored;
    }
    if (!_scrollController.hasClients) {
      return KeyEventResult.ignored;
    }
    final ScrollPosition position = _scrollController.position;
    final double? target = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown =>
        position.pixels + _arrowScrollDistance,
      LogicalKeyboardKey.arrowUp =>
        position.pixels - _arrowScrollDistance,
      LogicalKeyboardKey.pageDown =>
        position.pixels + position.viewportDimension,
      LogicalKeyboardKey.pageUp =>
        position.pixels - position.viewportDimension,
      LogicalKeyboardKey.home => position.minScrollExtent,
      LogicalKeyboardKey.end => position.maxScrollExtent,
      _ => null,
    };
    if (target == null) {
      return KeyEventResult.ignored;
    }
    final double clamped = target
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (clamped == position.pixels) {
      return KeyEventResult.handled;
    }
    _scrollController.jumpTo(clamped);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? child) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: Focus(
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: Scrollbar(
            controller: _scrollController,
            thumbVisibility: true,
            child: ListView(
              key: const Key('settings-scroll-view'),
              controller: _scrollController,
              primary: false,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
              children: <Widget>[
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (controller.error != null) ...<Widget>[
                          Material(
                            color: Theme.of(context).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: SelectableText(
                                controller.error!,
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (controller.status != null) ...<Widget>[
                          Material(
                            color: Theme.of(
                              context,
                            ).colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: SelectableText(
                                controller.status!,
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSecondaryContainer,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        OutlinedButton(
                          onPressed: controller.settingsBusy
                              ? null
                              : () => _editMyLearningChapterTitles(context),
                          child: const Text('Edit My Learning Chapter Titles'),
                        ),
                        const SizedBox(height: 24),
                        _SettingsSection(
                          title: 'Appearance',
                          subtitle:
                              'Choose Sun for a light appearance or Moon for a '
                              'dark appearance.',
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: <Widget>[
                              ChoiceChip(
                                avatar: const Icon(Icons.light_mode),
                                label: const Text('Sun'),
                                selected: controller.pidTheme == PidTheme.sun,
                                onSelected: controller.settingsBusy
                                    ? null
                                    : (bool selected) {
                                        if (selected) {
                                          controller.changePidTheme(
                                            PidTheme.sun,
                                          );
                                        }
                                      },
                              ),
                              ChoiceChip(
                                avatar: const Icon(Icons.dark_mode),
                                label: const Text('Moon'),
                                selected: controller.pidTheme == PidTheme.moon,
                                onSelected: controller.settingsBusy
                                    ? null
                                    : (bool selected) {
                                        if (selected) {
                                          controller.changePidTheme(
                                            PidTheme.moon,
                                          );
                                        }
                                      },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        _SettingsSection(
                          title: 'Original',
                          subtitle:
                              'Control whether PiD reminds you that Original '
                              'is a temporary workspace.',
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Show the Original editing warning',
                            ),
                            value: controller.showOriginalEditingReminder,
                            onChanged: controller.settingsBusy
                                ? null
                                : (bool show) {
                                    controller.setShowOriginalEditingReminder(
                                      show,
                                    );
                                  },
                          ),
                        ),
                        const SizedBox(height: 24),
                        _SettingsSection(
                          title: 'File Locations',
                          subtitle:
                              'These locations are displayed for reference. '
                              'PiD does not relocate or edit them here.',
                          child: Column(
                            children: <Widget>[
                              _PathRow(
                                label: 'PiD executable or installation',
                                path: controller.executablePath,
                                isDirectory: false,
                              ),
                              const Divider(height: 28),
                              _PathRow(
                                label: 'Authoritative PiD Lessons',
                                path: controller.authoritativeLessonsPath,
                                isDirectory: true,
                              ),
                              const Divider(height: 28),
                              _PathRow(
                                label: 'Developer-created content',
                                path: controller.developerContentPath,
                                isDirectory: true,
                              ),
                              const Divider(height: 28),
                              _PathRow(
                                label: 'Configuration directory',
                                path: controller.configurationDirectoryPath,
                                isDirectory: true,
                              ),
                              const Divider(height: 28),
                              _PathRow(
                                label: 'settings.json',
                                path: controller.settingsFilePath,
                                isDirectory: false,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        _SettingsSection(
                          title: 'Factory Fresh Reset',
                          subtitle: 'Development Only',
                          child: OutlinedButton.icon(
                            key: const Key('factory-fresh-reset-button'),
                            onPressed: controller.settingsBusy ||
                                    !controller.canFactoryFreshReset
                                ? null
                                : () => _confirmFactoryFreshReset(context),
                            icon: const Icon(Icons.warning_amber),
                            label: const Text('Factory Fresh Reset'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editMyLearningChapterTitles(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext context) =>
          _MyLearningChapterTitlesDialog(controller: controller),
    );
  }

  Future<void> _confirmFactoryFreshReset(BuildContext context) async {
    final NavigatorState navigator = Navigator.of(context);
    final bool confirmed = await showDialog<bool>(
          context: context,
          barrierDismissible: true,
          builder: (BuildContext context) =>
              const _FactoryFreshResetDialog(),
        ) ??
        false;
    if (!confirmed) {
      return;
    }
    final bool completed = await controller.factoryFreshReset();
    if (!completed || !navigator.mounted) {
      return;
    }
    await showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (BuildContext context) =>
          const _FactoryFreshResetSuccessDialog(),
    );
  }
}

class _MyLearningChapterTitlesDialog extends StatefulWidget {
  const _MyLearningChapterTitlesDialog({required this.controller});

  final PidController controller;

  @override
  State<_MyLearningChapterTitlesDialog> createState() =>
      _MyLearningChapterTitlesDialogState();
}

class _MyLearningChapterTitlesDialogState
    extends State<_MyLearningChapterTitlesDialog> {
  late final Map<int, TextEditingController> _controllers =
      <int, TextEditingController>{
        for (var chapter = 91; chapter <= 99; chapter++)
          chapter: TextEditingController(
            text:
                widget.controller.myLearningChapterTitles[chapter] ??
                'Unknown Title $chapter',
          ),
      };
  String? _error;
  bool _isInputError = false;
  bool _saving = false;

  void _reportInputRejection(int chapter, _TitleInputRejection reason) {
    setState(() {
      _isInputError = true;
      _error = switch (reason) {
        _TitleInputRejection.tooLong =>
          'Chapter $chapter: title cannot exceed 40 characters.',
        _TitleInputRejection.invalid =>
          'Chapter $chapter: invalid characters or spacing.',
      };
    });
  }

  void _clearInputError() {
    if (_isInputError) {
      _error = null;
      _isInputError = false;
    }
  }

  @override
  void dispose() {
    for (final TextEditingController controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final Map<int, String> trimmed = <int, String>{
      for (final entry in _controllers.entries)
        entry.key: entry.value.text.trimRight(),
    };
    for (var chapter = 91; chapter <= 99; chapter++) {
      final String title = trimmed[chapter]!;
      if (!FileSettingsRepository.isValidMyLearningChapterTitle(title)) {
        setState(() {
          _isInputError = false;
          _error = title.contains('-') && title.length >= 3 && title.length <= 40
              ? 'Chapter $chapter title: hyphens must be interior and non-consecutive.'
              : 'Chapter $chapter title must contain between 3 and 40 characters.';
        });
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
      _isInputError = false;
    });
    final bool saved = await widget.controller.saveMyLearningChapterTitles(
      trimmed,
    );
    if (!mounted) {
      return;
    }
    if (saved) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      _error =
          widget.controller.error ?? 'My Learning titles could not be saved.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit My Learning Chapter Titles'),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var chapter = 91; chapter <= 99; chapter++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 88,
                              child: Text('Chapter $chapter'),
                            ),
                            Expanded(
                              child: TextField(
                                key: ValueKey<String>('my-learning-title-$chapter'),
                                controller: _controllers[chapter],
                                enabled: !_saving,
                                inputFormatters: <TextInputFormatter>[
                                  _MyLearningTitleFormatter(
                                    onRejected: (_TitleInputRejection reason) =>
                                        _reportInputRejection(chapter, reason),
                                  ),
                                ],
                                onChanged: (_) => setState(_clearInputError),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Clear Chapter $chapter title',
                              constraints: const BoxConstraints.tightFor(
                                width: 40,
                                height: 40,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: _saving
                                  ? null
                                  : () => setState(() {
                                      _controllers[chapter]!.clear();
                                      _clearInputError();
                                    }),
                              icon: const Icon(Icons.close),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 160,
                              child: Text(
                                '${(40 - _controllers[chapter]!.text.length).clamp(0, 40)} characters remaining',
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

enum _TitleInputRejection { tooLong, invalid }

class _MyLearningTitleFormatter extends TextInputFormatter {
  const _MyLearningTitleFormatter({required this.onRejected});

  final ValueChanged<_TitleInputRejection> onRejected;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length > 40) {
      onRejected(_TitleInputRejection.tooLong);
      return oldValue;
    }
    if (newValue.text.isEmpty ||
        RegExp(r'^[A-Za-z-](?:[A-Za-z0-9-]| (?=[A-Za-z0-9-])| +$)*$')
            .hasMatch(newValue.text)) {
      return newValue;
    }
    onRejected(_TitleInputRejection.invalid);
    return oldValue;
  }
}

class _FactoryFreshResetDialog extends StatefulWidget {
  const _FactoryFreshResetDialog();

  @override
  State<_FactoryFreshResetDialog> createState() =>
      _FactoryFreshResetDialogState();
}

class _FactoryFreshResetDialogState extends State<_FactoryFreshResetDialog> {
  static const String confirmation = 'Factory Fresh Reset';

  late final TextEditingController _controller = TextEditingController();

  bool get _confirmed => _controller.text == confirmation;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: <Widget>[
          const Expanded(child: Text('Factory Fresh Reset')),
          IconButton(
            tooltip: 'Close Factory Fresh Reset',
            onPressed: () => Navigator.pop(context, false),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Development Only'),
            const SizedBox(height: 16),
            const Text(
              'Factory Fresh Reset permanently deletes your custom PiD work\n'
              'and restores your settings to their original defaults.\n'
              'This operation cannot be undone.',
            ),
            const SizedBox(height: 20),
            const Text('To confirm, type exactly:\nFactory Fresh Reset'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('factory-fresh-reset-confirmation'),
              controller: _controller,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Confirmation',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
          child: const Text('Factory Fresh Reset'),
        ),
      ],
    );
  }
}

class _FactoryFreshResetSuccessDialog extends StatelessWidget {
  const _FactoryFreshResetSuccessDialog();

  static const String message =
      'Factory Fresh Reset completed successfully.';

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: false,
      child: AlertDialog(
        icon: const Icon(
          Icons.check_circle_outline,
          semanticLabel: 'Success',
        ),
        title: const Text('Factory Fresh Reset complete'),
        content: const Text(
          message,
          key: Key('factory-fresh-reset-success-message'),
        ),
        actions: <Widget>[
          FilledButton(
            key: const Key('factory-fresh-reset-success-ok'),
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(subtitle),
            const SizedBox(height: 24),
            child,
          ],
        ),
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({
    required this.label,
    required this.path,
    required this.isDirectory,
  });

  final String label;
  final String path;
  final bool isDirectory;

  @override
  Widget build(BuildContext context) {
    final String displayedPath = formatSettingsPath(
      path,
      isDirectory: isDirectory,
      isWindows: p.style == p.Style.windows,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: SelectableText(
                displayedPath,
                key: ValueKey<String>('path:$label'),
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: 'Copy $label',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: displayedPath));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$label copied.')),
                  );
                }
              },
              icon: const Icon(Icons.copy),
            ),
          ],
        ),
      ],
    );
  }
}
