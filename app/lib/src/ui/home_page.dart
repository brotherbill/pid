import 'package:material_ui/material_ui.dart';

import '../core/pid_exception.dart';
import '../models.dart';
import '../pid_controller.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    required this.controller,
    required this.startupError,
    super.key,
  });

  final PidController? controller;
  final PidException? startupError;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final TextEditingController _chapterController = TextEditingController(
    text: widget.controller?.chapter ?? '01',
  );
  final TextEditingController _filterController = TextEditingController();
  final FocusNode _chapterFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _chapterFocusNode.addListener(_handleChapterFocusChanged);
    widget.controller?.initialize().then((_) {
      if (mounted && widget.controller != null) {
        _chapterController.text = widget.controller!.chapter;
      }
    });
    widget.controller?.addListener(_handleControllerChanged);
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_handleControllerChanged);
    _chapterFocusNode.removeListener(_handleChapterFocusChanged);
    _chapterFocusNode.dispose();
    _chapterController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handleChapterFocusChanged() async {
    final PidController? controller = widget.controller;
    if (_chapterFocusNode.hasFocus || controller == null || controller.busy) {
      return;
    }

    final String chapter = _chapterController.text;
    if (chapter == controller.chapter) {
      return;
    }
    await _changeChapter(chapter);
  }

  Future<void> _changeChapter(String value) async {
    final PidController? controller = widget.controller;
    if (controller == null) {
      return;
    }
    if (await controller.changeChapter(value)) {
      _chapterController.text = controller.chapter;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.startupError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('PiD')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SelectableText(widget.startupError.toString()),
          ),
        ),
      );
    }

    final PidController controller = widget.controller!;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PiD — Programming in D'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh tool detection',
            onPressed: controller.busy ? null : controller.refreshToolsFromUser,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 160,
                  child: TextField(
                    controller: _chapterController,
                    focusNode: _chapterFocusNode,
                    enabled: !controller.busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Chapter',
                      hintText: '00–90',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                OutlinedButton(
                  onPressed: controller.busy
                      ? null
                      : () => _changeChapter(_chapterController.text),
                  child: const Text('Refresh Chapter'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: _filterController,
                    enabled: !controller.busy,
                    decoration: const InputDecoration(
                      labelText: 'Filter lessons',
                      hintText: 'Spaces and underscores are equivalent',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: controller.changeFilter,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (controller.error != null) ...<Widget>[
              _Message(
                icon: Icons.error_outline,
                text: controller.error!,
                color: Theme.of(context).colorScheme.errorContainer,
                foreground: Theme.of(context).colorScheme.onErrorContainer,
              ),
              const SizedBox(height: 12),
            ],
            if (controller.restoreFailure != null) ...<Widget>[
              _RestoreFailurePanel(controller: controller),
              const SizedBox(height: 12),
            ],
            if (controller.status != null) ...<Widget>[
              _Message(
                icon: Icons.check_circle_outline,
                text: controller.status!,
                color: Theme.of(context).colorScheme.secondaryContainer,
                foreground: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: controller.restoreProgress != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          SelectableText(
                            controller.restoreProgress!,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : controller.busy
                  ? const Center(child: CircularProgressIndicator())
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          flex: 4,
                          child: _LessonsPanel(controller: controller),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 5,
                          child: _ProjectsPanel(controller: controller),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                if (controller.selectedProject != null)
                  SelectableText(
                    controller.selectedProject!.directory.path,
                    textAlign: TextAlign.right,
                  ),
                if (controller.selectedProject != null)
                  const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: controller.canSave
                          ? () => _showSaveDialog(controller)
                          : null,
                      icon: const Icon(Icons.save_as),
                      label: const Text('Save Project As...'),
                    ),
                    OutlinedButton.icon(
                      onPressed: controller.canRestoreOriginal
                          ? () => _confirmRestore(controller)
                          : null,
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore Original & Open in VS Code'),
                    ),
                    FilledButton.icon(
                      onPressed: controller.canLaunch
                          ? controller.launchSelectedProject
                          : null,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Open in VS Code'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRestore(PidController controller) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Restore Original Lesson?'),
          content: const SelectableText(
            'All changes to this sandbox will be permanently lost.\n'
            'Saved projects will not be affected.',
          ),
          actions: <Widget>[
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Restore & Open'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      await controller.restoreOriginalAndOpen();
    }
  }

  Future<void> _showSaveDialog(PidController controller) async {
    final TextEditingController nameController = TextEditingController();
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Save Project As'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'New project name',
              hintText: 'hello_world_2',
            ),
            onSubmitted: (String value) => Navigator.pop(context, value),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, nameController.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    nameController.dispose();
    if (name != null) {
      await controller.saveProjectAs(name);
    }
  }
}

class _LessonsPanel extends StatelessWidget {
  const _LessonsPanel({required this.controller});

  final PidController controller;

  @override
  Widget build(BuildContext context) {
    final List<Lesson> lessons = controller.filteredLessons;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '${controller.availableLessons.length} Lessons in Chapter ${controller.chapter}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (lessons.isEmpty)
              Expanded(
                child: Center(
                  child: SelectableText(
                    controller.filter.isEmpty
                        ? 'No lessons in Chapter ${controller.chapter}.'
                        : 'No lessons match the current filter.',
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  itemCount: lessons.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext context, int index) {
                    final Lesson lesson = lessons[index];
                    final bool selected =
                        controller.selectedLesson?.id == lesson.id;
                    return ListTile(
                      selected: selected,
                      selectedTileColor: Theme.of(context)
                          .colorScheme
                          .secondaryContainer,
                      selectedColor: Theme.of(context)
                          .colorScheme
                          .onSecondaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      title: Text(lesson.displayName),
                      subtitle: Text(
                        'Page ${lesson.page} · project ${lesson.projectLetter}',
                      ),
                      onTap: () => controller.selectLesson(lesson),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProjectsPanel extends StatelessWidget {
  const _ProjectsPanel({required this.controller});

  final PidController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Projects for ${controller.selectedLesson?.displayName ?? 'lesson'}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (controller.availableProjects.isEmpty)
              const Expanded(
                child: Center(
                  child: SelectableText(
                    'Select a lesson to prepare its sandbox.',
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  itemCount: controller.availableProjects.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext context, int index) {
                    final Project project = controller.availableProjects[index];
                    final bool selected =
                        controller.selectedProject?.id == project.id;
                    return ListTile(
                      selected: selected,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      leading: Icon(
                        project.kind == ProjectKind.definitive
                            ? Icons.inventory_2
                            : Icons.content_copy,
                      ),
                      title: Text(project.name),
                      subtitle: Text(
                        '${project.kindLabel} · ${project.createdAt.toLocal().toIso8601String()}',
                      ),
                      onTap: () => controller.selectProject(project),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RestoreFailurePanel extends StatelessWidget {
  const _RestoreFailurePanel({required this.controller});

  final PidController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SelectableText(
            controller.restoreFailure!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onErrorContainer,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: controller.dismissRestoreFailure,
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    required this.color,
    required this.foreground,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: SelectableText(text, style: TextStyle(color: foreground)),
          ),
        ],
      ),
    );
  }
}
