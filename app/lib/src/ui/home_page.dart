import 'package:material_ui/material_ui.dart';

import '../core/pid_exception.dart';
import '../custom_lesson_store.dart';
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

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final TextEditingController _chapterController = TextEditingController(
    text: widget.controller?.chapter ?? '01',
  );
  final TextEditingController _filterController = TextEditingController();
  final FocusNode _chapterFocusNode = FocusNode();
  final ScrollController _lessonScrollController = ScrollController();
  final ScrollController _projectScrollController = ScrollController();
  final GlobalKey _busyStackKey = GlobalKey();
  bool _preserveListsDuringSelection = false;
  bool _preserveListsDuringLaunch = false;
  Offset? _busyClickAnchor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    WidgetsBinding.instance.removeObserver(this);
    widget.controller?.removeListener(_handleControllerChanged);
    _chapterFocusNode.removeListener(_handleChapterFocusChanged);
    _chapterFocusNode.dispose();
    _chapterController.dispose();
    _filterController.dispose();
    _lessonScrollController.dispose();
    _projectScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  void _handleControllerChanged() {
    if (mounted) {
      if (widget.controller?.busy == false) {
        _busyClickAnchor = null;
      }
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

  Future<void> _launchSelectedProject(PidController controller) async {
    if (_preserveListsDuringLaunch || !controller.canLaunch) {
      return;
    }
    setState(() {
      _preserveListsDuringLaunch = true;
    });
    try {
      await controller.launchSelectedProject();
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringLaunch = false;
        });
      }
    }
  }

  Future<void> _selectLesson(PidController controller, Lesson lesson) async {
    setState(() {
      _preserveListsDuringSelection = true;
    });
    try {
      await controller.selectLesson(lesson);
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringSelection = false;
        });
      }
    }
  }

  Future<void> _selectProject(PidController controller, Project project) async {
    setState(() {
      _preserveListsDuringSelection = true;
    });
    try {
      await controller.selectProject(project);
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringSelection = false;
        });
      }
    }
  }

  Future<void> _selectCustomLesson(
    PidController controller,
    CustomLesson lesson,
  ) async {
    setState(() {
      _preserveListsDuringSelection = true;
    });
    try {
      await controller.selectCustomLesson(lesson);
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringSelection = false;
        });
      }
    }
  }

  Future<void> _selectCustomProject(
    PidController controller,
    Project project,
  ) async {
    setState(() {
      _preserveListsDuringSelection = true;
    });
    try {
      await controller.selectCustomProject(project);
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringSelection = false;
        });
      }
    }
  }

  void _captureBusyClick(Offset globalPosition) {
    setState(() {
      _busyClickAnchor = globalPosition;
    });
  }

  ButtonStyle _tabStyle(BuildContext context, {required bool selected}) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return OutlinedButton.styleFrom(
      backgroundColor: selected ? colors.secondaryContainer : null,
      foregroundColor: selected ? colors.onSecondaryContainer : null,
    );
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
    final bool lessonSelectionBusy =
        controller.busy &&
        controller.selectedLesson != null &&
        controller.selectedProject == null;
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
            Wrap(
              spacing: 8,
              children: <Widget>[
                OutlinedButton(
                  onPressed: controller.busy
                      ? null
                      : () => controller.changeTab(LessonTab.pidLessons),
                  style: _tabStyle(
                    context,
                    selected: controller.tab == LessonTab.pidLessons,
                  ),
                  child: const Text('PiD Lessons'),
                ),
                OutlinedButton(
                  onPressed: controller.busy
                      ? null
                      : () => controller.changeTab(LessonTab.myLessons),
                  style: _tabStyle(
                    context,
                    selected: controller.tab == LessonTab.myLessons,
                  ),
                  child: const Text('My Lessons'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (controller.tab == LessonTab.pidLessons)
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
              )
            else
              TextField(
                enabled: !controller.busy,
                decoration: const InputDecoration(
                  labelText: 'Filter custom lessons',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: controller.changeCustomFilter,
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
                  : controller.busy &&
                        !_preserveListsDuringSelection &&
                        !_preserveListsDuringLaunch
                  ? Center(
                      child: CircularProgressIndicator(
                        key: lessonSelectionBusy
                            ? const Key('lesson-selection-wait')
                            : null,
                      ),
                    )
                  : LayoutBuilder(
                      builder:
                          (BuildContext context, BoxConstraints constraints) {
                            final RenderBox? stackBox =
                                _busyStackKey.currentContext?.findRenderObject()
                                    as RenderBox?;
                            final Offset? localAnchor =
                                _busyClickAnchor == null || stackBox == null
                                ? null
                                : stackBox.globalToLocal(_busyClickAnchor!);
                            const double indicatorWidth = 52;
                            const double indicatorHeight = 52;
                            final double left = localAnchor == null
                                ? 0
                                : (localAnchor.dx + 12).clamp(
                                    0,
                                    (constraints.maxWidth - indicatorWidth)
                                        .clamp(0, double.infinity),
                                  );
                            final double top = localAnchor == null
                                ? 0
                                : (localAnchor.dy + 12).clamp(
                                    0,
                                    (constraints.maxHeight - indicatorHeight)
                                        .clamp(0, double.infinity),
                                  );
                            return Stack(
                              key: _busyStackKey,
                              children: <Widget>[
                                IgnorePointer(
                                  ignoring: controller.busy,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children:
                                        controller.tab == LessonTab.pidLessons
                                        ? <Widget>[
                                            Expanded(
                                              flex: 4,
                                              child: _LessonsPanel(
                                                controller: controller,
                                                scrollController:
                                                    _lessonScrollController,
                                                onTapDown: _captureBusyClick,
                                                onSelect: (Lesson lesson) =>
                                                    _selectLesson(
                                                      controller,
                                                      lesson,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 16),
                                            Expanded(
                                              flex: 5,
                                              child: _ProjectsPanel(
                                                controller: controller,
                                                scrollController:
                                                    _projectScrollController,
                                                onTapDown: _captureBusyClick,
                                                onSelect: (Project project) =>
                                                    _selectProject(
                                                      controller,
                                                      project,
                                                    ),
                                                onCreateVariant: () =>
                                                    _showVariantNameDialog(
                                                      controller,
                                                      action:
                                                          _VariantAction.create,
                                                    ),
                                                onRenameVariant: () =>
                                                    _showVariantNameDialog(
                                                      controller,
                                                      action:
                                                          _VariantAction.rename,
                                                    ),
                                                onDeleteVariant: () =>
                                                    _confirmDeleteVariant(
                                                      controller,
                                                    ),
                                              ),
                                            ),
                                          ]
                                        : <Widget>[
                                            Expanded(
                                              flex: 4,
                                              child: _CustomLessonsPanel(
                                                controller: controller,
                                                scrollController:
                                                    _lessonScrollController,
                                                onTapDown: _captureBusyClick,
                                                onSelect:
                                                    (CustomLesson lesson) =>
                                                        _selectCustomLesson(
                                                          controller,
                                                          lesson,
                                                        ),
                                              ),
                                            ),
                                            const SizedBox(width: 16),
                                            Expanded(
                                              flex: 5,
                                              child: _CustomProjectsPanel(
                                                controller: controller,
                                                scrollController:
                                                    _projectScrollController,
                                                onTapDown: _captureBusyClick,
                                                onSelect: (Project project) =>
                                                    _selectCustomProject(
                                                      controller,
                                                      project,
                                                    ),
                                                onCreateVariant: () =>
                                                    _showVariantNameDialog(
                                                      controller,
                                                      action:
                                                          _VariantAction.create,
                                                    ),
                                                onRenameVariant: () =>
                                                    _showVariantNameDialog(
                                                      controller,
                                                      action:
                                                          _VariantAction.rename,
                                                    ),
                                                onDeleteVariant: () =>
                                                    _confirmDeleteVariant(
                                                      controller,
                                                    ),
                                              ),
                                            ),
                                          ],
                                  ),
                                ),
                                if (controller.busy && localAnchor != null)
                                  Positioned(
                                    left: left,
                                    top: top,
                                    child: IgnorePointer(
                                      child: SizedBox(
                                        key: const Key(
                                          'lesson-selection-wait-panel',
                                        ),
                                        width: indicatorWidth,
                                        height: indicatorHeight,
                                        child: Material(
                                          elevation: 2,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          color: Theme.of(context)
                                              .colorScheme
                                              .surface,
                                          child: const Center(
                                            child: SizedBox(
                                              width: 24,
                                              height: 24,
                                              child: CircularProgressIndicator(
                                                key: Key(
                                                  'lesson-selection-wait',
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                    ),
            ),
            const SizedBox(height: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                if (controller.activeSelectedProject != null)
                  SelectableText(
                    controller.activeSelectedProject!.directory.path,
                    textAlign: TextAlign.right,
                  ),
                if (controller.activeSelectedProject != null)
                  const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: <Widget>[
                    if (controller.tab == LessonTab.myLessons) ...<Widget>[
                      OutlinedButton.icon(
                        onPressed: controller.busy
                            ? null
                            : () => _showNewLessonDialog(controller),
                        icon: const Icon(Icons.add),
                        label: const Text('New Lesson'),
                      ),
                      OutlinedButton.icon(
                        onPressed: controller.canDeleteCustomLesson
                            ? () => _confirmDeleteLesson(controller)
                            : null,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete Lesson'),
                      ),
                    ],
                    if (controller.tab == LessonTab.pidLessons)
                      OutlinedButton.icon(
                        onPressed: controller.canRestoreOriginal
                            ? () => _confirmRestore(controller)
                            : null,
                        icon: const Icon(Icons.restore),
                        label: const Text('Restore Original & Open in VS Code'),
                      ),
                    FilledButton.icon(
                      onPressed: controller.canLaunch
                          ? () => _launchSelectedProject(controller)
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
            'Changes to original lesson files will be permanently lost.\n'
            'Unrelated learner-created files will be preserved.\n'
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

  Future<void> _showVariantNameDialog(
    PidController controller, {
    required _VariantAction action,
  }) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _VariantNameDialog(
        action: action,
        initialName: action == _VariantAction.rename
            ? controller.activeSelectedProject?.name ?? ''
            : '',
      ),
    );
    if (name != null) {
      if (action == _VariantAction.create) {
        await controller.createVariant(name);
      } else {
        await controller.renameVariant(name);
      }
    }
  }

  Future<void> _confirmDeleteVariant(PidController controller) async {
    final Project? project = controller.activeSelectedProject;
    if (project == null) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Delete Variant?'),
        content: SelectableText(
          'Permanently delete variant "${project.name}"?\n'
          'The Original and sibling variants will not be affected.',
        ),
        actions: <Widget>[
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete Variant'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteVariant();
    }
  }

  Future<void> _showNewLessonDialog(PidController controller) async {
    final TextEditingController lessonController = TextEditingController();
    final TextEditingController projectController = TextEditingController(
      text: 'Hello World',
    );
    final (String, String)? names = await showDialog<(String, String)>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('New Custom Lesson'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: lessonController,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Lesson name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: projectController,
                decoration: const InputDecoration(
                  labelText: 'Initial project name',
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, (
                lessonController.text,
                projectController.text,
              )),
              child: const Text('Create'),
            ),
          ],
        );
      },
    );
    lessonController.dispose();
    projectController.dispose();
    if (names != null) {
      await controller.createCustomLesson(names.$1, names.$2);
    }
  }

  Future<void> _confirmDeleteLesson(PidController controller) async {
    final CustomLesson? lesson = controller.selectedCustomLesson;
    if (lesson == null) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Delete Custom Lesson?'),
          content: SelectableText(
            'Permanently delete "${lesson.name}" and all of its projects?\n'
            'This cannot be undone.',
          ),
          actions: <Widget>[
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete Lesson'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      await controller.deleteCustomLesson();
    }
  }
}

class _LessonsPanel extends StatefulWidget {
  const _LessonsPanel({
    required this.controller,
    required this.scrollController,
    required this.onTapDown,
    required this.onSelect,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset globalPosition) onTapDown;
  final Future<void> Function(Lesson lesson) onSelect;

  @override
  State<_LessonsPanel> createState() => _LessonsPanelState();
}

class _LessonsPanelState extends State<_LessonsPanel> {
  static const double _lessonTileExtent = 78;

  final Map<String, GlobalKey> _lessonKeys = <String, GlobalKey>{};
  bool _visibilityScheduled = false;

  GlobalKey _keyFor(Lesson lesson) {
    return _lessonKeys.putIfAbsent(lesson.id, GlobalKey.new);
  }

  void _scheduleSelectionVisibility() {
    if (_visibilityScheduled || widget.controller.availableLessons.isEmpty) {
      return;
    }
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (mounted) {
        _ensureSelectionVisible();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _ensureSelectionVisible() {
    final List<Lesson> lessons = widget.controller.filteredLessons;
    final int selectedIndex = lessons.indexWhere(
      (Lesson lesson) => lesson.id == widget.controller.selectedLesson?.id,
    );
    if (selectedIndex < 0 || !widget.scrollController.hasClients) {
      return;
    }

    final int successorIndex = selectedIndex + 1 < lessons.length
        ? selectedIndex + 1
        : selectedIndex;
    final BuildContext? selectedContext =
        _lessonKeys[lessons[selectedIndex].id]?.currentContext;
    final BuildContext? successorContext =
        _lessonKeys[lessons[successorIndex].id]?.currentContext;
    if (selectedContext == null || successorContext == null) {
      final double target = (selectedIndex * _lessonTileExtent)
          .clamp(
            widget.scrollController.position.minScrollExtent,
            widget.scrollController.position.maxScrollExtent,
          )
          .toDouble();
      if ((widget.scrollController.offset - target).abs() > 0.5) {
        widget.scrollController.jumpTo(target);
        _scheduleSelectionVisibility();
      }
      return;
    }

    final RenderBox selectedBox =
        selectedContext.findRenderObject()! as RenderBox;
    final RenderBox successorBox =
        successorContext.findRenderObject()! as RenderBox;
    final RenderBox viewport =
        widget.scrollController.position.context.storageContext
                .findRenderObject()!
            as RenderBox;
    final Rect viewportRect =
        viewport.localToGlobal(Offset.zero) & viewport.size;
    final Rect selectedRect =
        selectedBox.localToGlobal(Offset.zero) & selectedBox.size;
    final Rect successorRect =
        successorBox.localToGlobal(Offset.zero) & successorBox.size;

    double delta = 0;
    if (selectedRect.top < viewportRect.top) {
      delta = selectedRect.top - viewportRect.top;
    } else if (successorRect.bottom > viewportRect.bottom) {
      delta = successorRect.bottom - viewportRect.bottom;
    }
    if (delta != 0) {
      widget.scrollController.jumpTo(
        (widget.scrollController.offset + delta).clamp(
          widget.scrollController.position.minScrollExtent,
          widget.scrollController.position.maxScrollExtent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final PidController controller = widget.controller;
    final List<Lesson> lessons = controller.filteredLessons;
    _scheduleSelectionVisibility();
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
                child: ExcludeFocus(
                  child: ListView.builder(
                    controller: widget.scrollController,
                    itemExtent: _lessonTileExtent,
                    itemCount: lessons.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Lesson lesson = lessons[index];
                      final int lessonIndex =
                          controller.availableLessons.indexWhere(
                            (Lesson availableLesson) =>
                                availableLesson.id == lesson.id,
                          ) +
                          1;
                      final bool selected =
                          controller.selectedLesson?.id == lesson.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Listener(
                          onPointerDown: (PointerDownEvent event) =>
                              widget.onTapDown(event.position),
                          child: ListTile(
                            key: _keyFor(lesson),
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
                            leading: SizedBox(
                              width: 48,
                              child: Text(
                                '$lessonIndex',
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontSize: 24),
                              ),
                            ),
                            title: Text(lesson.displayName),
                            subtitle: Text(
                              'Page ${lesson.page} · project ${lesson.projectLetter}',
                            ),
                            onTap: () {
                              widget.onSelect(lesson);
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProjectsPanel extends StatefulWidget {
  const _ProjectsPanel({
    required this.controller,
    required this.scrollController,
    required this.onTapDown,
    required this.onSelect,
    required this.onCreateVariant,
    required this.onRenameVariant,
    required this.onDeleteVariant,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset globalPosition) onTapDown;
  final Future<void> Function(Project project) onSelect;
  final VoidCallback onCreateVariant;
  final VoidCallback onRenameVariant;
  final VoidCallback onDeleteVariant;

  @override
  State<_ProjectsPanel> createState() => _ProjectsPanelState();
}

class _ProjectsPanelState extends State<_ProjectsPanel> {
  static const double _projectTileExtent = 78;

  final Map<String, GlobalKey> _projectKeys = <String, GlobalKey>{};
  bool _visibilityScheduled = false;

  GlobalKey _keyFor(Project project) {
    return _projectKeys.putIfAbsent(project.id, GlobalKey.new);
  }

  void _scheduleSelectionVisibility() {
    if (_visibilityScheduled || widget.controller.availableProjects.isEmpty) {
      return;
    }
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (mounted) {
        _ensureSelectionVisible();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _ensureSelectionVisible() {
    final List<Project> projects = widget.controller.availableProjects;
    final int selectedIndex = projects.indexWhere(
      (Project project) => project.id == widget.controller.selectedProject?.id,
    );
    if (selectedIndex < 0 || !widget.scrollController.hasClients) {
      return;
    }

    final int predecessorIndex = selectedIndex > 0
        ? selectedIndex - 1
        : selectedIndex;
    final int successorIndex = selectedIndex + 1 < projects.length
        ? selectedIndex + 1
        : selectedIndex;
    final BuildContext? predecessorContext =
        _projectKeys[projects[predecessorIndex].id]?.currentContext;
    final BuildContext? selectedContext =
        _projectKeys[projects[selectedIndex].id]?.currentContext;
    final BuildContext? successorContext =
        _projectKeys[projects[successorIndex].id]?.currentContext;
    if (predecessorContext == null ||
        selectedContext == null ||
        successorContext == null) {
      _jumpToEstimatedSelection(selectedIndex);
      return;
    }

    final RenderBox predecessorBox =
        predecessorContext.findRenderObject()! as RenderBox;
    final RenderBox selectedBox =
        selectedContext.findRenderObject()! as RenderBox;
    final RenderBox successorBox =
        successorContext.findRenderObject()! as RenderBox;
    final RenderBox viewport =
        widget.scrollController.position.context.storageContext
                .findRenderObject()!
            as RenderBox;
    final Rect viewportRect =
        viewport.localToGlobal(Offset.zero) & viewport.size;
    final Rect predecessorRect =
        predecessorBox.localToGlobal(Offset.zero) & predecessorBox.size;
    final Rect selectedRect =
        selectedBox.localToGlobal(Offset.zero) & selectedBox.size;
    final Rect successorRect =
        successorBox.localToGlobal(Offset.zero) & successorBox.size;

    double delta = 0;
    if (predecessorRect.top < viewportRect.top) {
      delta = predecessorRect.top - viewportRect.top;
    } else if (selectedRect.top < viewportRect.top) {
      delta = selectedRect.top - viewportRect.top;
    } else if (successorRect.bottom > viewportRect.bottom) {
      delta = successorRect.bottom - viewportRect.bottom;
    }
    if (delta != 0) {
      widget.scrollController.jumpTo(
        (widget.scrollController.offset + delta).clamp(
          widget.scrollController.position.minScrollExtent,
          widget.scrollController.position.maxScrollExtent,
        ),
      );
    }
  }

  void _jumpToEstimatedSelection(int selectedIndex) {
    final double target = (selectedIndex * _projectTileExtent)
        .clamp(
          widget.scrollController.position.minScrollExtent,
          widget.scrollController.position.maxScrollExtent,
        )
        .toDouble();
    if ((widget.scrollController.offset - target).abs() > 0.5) {
      widget.scrollController.jumpTo(target);
      _scheduleSelectionVisibility();
    }
  }

  @override
  Widget build(BuildContext context) {
    final PidController controller = widget.controller;
    _scheduleSelectionVisibility();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Projects for ${controller.selectedLesson?.displayName ?? 'lesson'}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                _VariantActions(
                  controller: controller,
                  onCreate: widget.onCreateVariant,
                  onRename: widget.onRenameVariant,
                  onDelete: widget.onDeleteVariant,
                ),
              ],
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
                child: ExcludeFocus(
                  child: ListView.builder(
                    controller: widget.scrollController,
                    itemExtent: _projectTileExtent,
                    itemCount: controller.availableProjects.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Project project =
                          controller.availableProjects[index];
                      final bool selected =
                          controller.selectedProject?.id == project.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Listener(
                          onPointerDown: (PointerDownEvent event) =>
                              widget.onTapDown(event.position),
                          child: ListTile(
                            key: _keyFor(project),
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
                            leading: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                SizedBox(
                                  width: 48,
                                  child: Text(
                                    '${index + 1}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(fontSize: 24),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  project.kind == ProjectKind.definitive
                                      ? Icons.inventory_2
                                      : Icons.content_copy,
                                ),
                              ],
                            ),
                            title: Text(
                              project.isOriginal ? 'Original' : project.name,
                            ),
                            subtitle: Text(
                              project.isOriginal
                                  ? '${project.kindLabel} · protected'
                                  : 'Variant · ${project.createdAt.toLocal().toIso8601String()}',
                            ),
                            onTap: () {
                              widget.onSelect(project);
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CustomLessonsPanel extends StatefulWidget {
  const _CustomLessonsPanel({
    required this.controller,
    required this.scrollController,
    required this.onTapDown,
    required this.onSelect,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset) onTapDown;
  final Future<void> Function(CustomLesson) onSelect;

  @override
  State<_CustomLessonsPanel> createState() => _CustomLessonsPanelState();
}

class _CustomLessonsPanelState extends State<_CustomLessonsPanel> {
  final Map<String, GlobalKey> _keys = <String, GlobalKey>{};
  bool _scheduled = false;

  void _scheduleVisibility() {
    if (_scheduled || widget.controller.filteredCustomLessons.isEmpty) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) {
        _ensureVisible(_selectedIndex());
      }
    });
  }

  int _selectedIndex() => widget.controller.filteredCustomLessons.indexWhere(
    (CustomLesson lesson) =>
        lesson.id == widget.controller.selectedCustomLesson?.id,
  );

  void _ensureVisible(int selectedIndex) {
    if (selectedIndex < 0 || !widget.scrollController.hasClients) {
      return;
    }
    final List<CustomLesson> lessons = widget.controller.filteredCustomLessons;
    final int successor = selectedIndex + 1 < lessons.length
        ? selectedIndex + 1
        : selectedIndex;
    final BuildContext? first =
        _keys[lessons[selectedIndex].id]?.currentContext;
    final BuildContext? second = _keys[lessons[successor].id]?.currentContext;
    if (first == null || second == null) {
      widget.scrollController.jumpTo(
        (selectedIndex * 78.0).clamp(
          widget.scrollController.position.minScrollExtent,
          widget.scrollController.position.maxScrollExtent,
        ),
      );
      return;
    }
    final RenderBox viewport =
        widget.scrollController.position.context.storageContext
                .findRenderObject()!
            as RenderBox;
    final Rect viewportRect =
        viewport.localToGlobal(Offset.zero) & viewport.size;
    final RenderBox selectedBox = first.findRenderObject()! as RenderBox;
    final RenderBox successorBox = second.findRenderObject()! as RenderBox;
    final Rect selectedRect =
        selectedBox.localToGlobal(Offset.zero) & selectedBox.size;
    final Rect successorRect =
        successorBox.localToGlobal(Offset.zero) & successorBox.size;
    double delta = 0;
    if (selectedRect.top < viewportRect.top) {
      delta = selectedRect.top - viewportRect.top;
    } else if (successorRect.bottom > viewportRect.bottom) {
      delta = successorRect.bottom - viewportRect.bottom;
    }
    if (delta != 0) {
      widget.scrollController.jumpTo(
        (widget.scrollController.offset + delta).clamp(
          widget.scrollController.position.minScrollExtent,
          widget.scrollController.position.maxScrollExtent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _scheduleVisibility();
    final List<CustomLesson> lessons = widget.controller.filteredCustomLessons;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${widget.controller.availableCustomLessons.length} Custom Lessons',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                _SortMenu(
                  value: widget.controller.customLessonSort,
                  onChanged: widget.controller.busy
                      ? null
                      : widget.controller.changeCustomLessonSort,
                  label: 'Lesson sort',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (lessons.isEmpty)
              Expanded(
                child: Center(
                  child: SelectableText(
                    widget.controller.customFilter.isEmpty
                        ? 'No custom lessons yet.'
                        : 'No custom lessons match the current filter.',
                  ),
                ),
              )
            else
              Expanded(
                child: ExcludeFocus(
                  child: ListView.builder(
                    controller: widget.scrollController,
                    itemExtent: 78,
                    itemCount: lessons.length,
                    itemBuilder: (BuildContext context, int index) {
                      final CustomLesson lesson = lessons[index];
                      final bool selected =
                          widget.controller.selectedCustomLesson?.id ==
                          lesson.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Listener(
                          onPointerDown: (PointerDownEvent event) =>
                              widget.onTapDown(event.position),
                          child: ListTile(
                            key: _keys.putIfAbsent(lesson.id, GlobalKey.new),
                            selected: selected,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            title: Text(lesson.name),
                            subtitle: Text(
                              '${lesson.projects.length} '
                              '${lesson.projects.length == 1 ? 'project' : 'projects'}',
                            ),
                            onTap: () => widget.onSelect(lesson),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CustomProjectsPanel extends StatefulWidget {
  const _CustomProjectsPanel({
    required this.controller,
    required this.scrollController,
    required this.onTapDown,
    required this.onSelect,
    required this.onCreateVariant,
    required this.onRenameVariant,
    required this.onDeleteVariant,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset) onTapDown;
  final Future<void> Function(Project) onSelect;
  final VoidCallback onCreateVariant;
  final VoidCallback onRenameVariant;
  final VoidCallback onDeleteVariant;

  @override
  State<_CustomProjectsPanel> createState() => _CustomProjectsPanelState();
}

class _CustomProjectsPanelState extends State<_CustomProjectsPanel> {
  final Map<String, GlobalKey> _keys = <String, GlobalKey>{};
  bool _scheduled = false;

  void _scheduleVisibility() {
    if (_scheduled || widget.controller.availableCustomProjects.isEmpty) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !widget.scrollController.hasClients) {
        return;
      }
      final List<Project> projects = widget.controller.availableCustomProjects;
      final int index = projects.indexWhere(
        (Project project) =>
            project.id == widget.controller.selectedCustomProject?.id,
      );
      if (index < 0) {
        return;
      }
      final int successor = index + 1 < projects.length ? index + 1 : index;
      final int predecessor = index > 0 ? index - 1 : index;
      final BuildContext? preceding =
          _keys[projects[predecessor].id]?.currentContext;
      final BuildContext? selected = _keys[projects[index].id]?.currentContext;
      final BuildContext? following =
          _keys[projects[successor].id]?.currentContext;
      if (preceding == null || selected == null || following == null) {
        widget.scrollController.jumpTo(
          (index * 78.0).clamp(
            widget.scrollController.position.minScrollExtent,
            widget.scrollController.position.maxScrollExtent,
          ),
        );
        return;
      }
      final RenderBox selectedBox = selected.findRenderObject()! as RenderBox;
      final RenderBox precedingBox = preceding.findRenderObject()! as RenderBox;
      final RenderBox followingBox = following.findRenderObject()! as RenderBox;
      final RenderBox viewport =
          widget.scrollController.position.context.storageContext
                  .findRenderObject()!
              as RenderBox;
      final Rect viewportRect =
          viewport.localToGlobal(Offset.zero) & viewport.size;
      final Rect selectedRect =
          selectedBox.localToGlobal(Offset.zero) & selectedBox.size;
      final Rect precedingRect =
          precedingBox.localToGlobal(Offset.zero) & precedingBox.size;
      final Rect followingRect =
          followingBox.localToGlobal(Offset.zero) & followingBox.size;
      double delta = 0;
      if (precedingRect.top < viewportRect.top) {
        delta = precedingRect.top - viewportRect.top;
      } else if (selectedRect.top < viewportRect.top) {
        delta = selectedRect.top - viewportRect.top;
      } else if (followingRect.bottom > viewportRect.bottom) {
        delta = followingRect.bottom - viewportRect.bottom;
      }
      if (delta != 0) {
        widget.scrollController.jumpTo(
          (widget.scrollController.offset + delta).clamp(
            widget.scrollController.position.minScrollExtent,
            widget.scrollController.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleVisibility();
    final List<Project> projects = widget.controller.availableCustomProjects;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Projects for ${widget.controller.selectedCustomLesson?.name ?? 'lesson'}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                _VariantActions(
                  controller: widget.controller,
                  onCreate: widget.onCreateVariant,
                  onRename: widget.onRenameVariant,
                  onDelete: widget.onDeleteVariant,
                ),
                _SortMenu(
                  value: widget.controller.customProjectSort,
                  onChanged: widget.controller.busy
                      ? null
                      : widget.controller.changeCustomProjectSort,
                  label: 'Project sort',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (projects.isEmpty)
              const Expanded(
                child: Center(child: SelectableText('Select a custom lesson.')),
              )
            else
              Expanded(
                child: ExcludeFocus(
                  child: ListView.builder(
                    controller: widget.scrollController,
                    itemExtent: 78,
                    itemCount: projects.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Project project = projects[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Listener(
                          onPointerDown: (PointerDownEvent event) =>
                              widget.onTapDown(event.position),
                          child: ListTile(
                            key: _keys.putIfAbsent(project.id, GlobalKey.new),
                            selected:
                                widget.controller.selectedCustomProject?.id ==
                                project.id,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            selectedColor: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                            title: Text(
                              project.isOriginal ? 'Original' : project.name,
                            ),
                            subtitle: Text(
                              project.isOriginal
                                  ? 'Protected Original'
                                  : 'Variant · ${project.createdAt.toLocal().toIso8601String()}',
                            ),
                            onTap: () => widget.onSelect(project),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SortMenu extends StatelessWidget {
  const _SortMenu({
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final CustomLessonSort value;
  final ValueChanged<CustomLessonSort>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DropdownButton<CustomLessonSort>(
      key: Key(label),
      value: value,
      underline: const SizedBox.shrink(),
      items: const <DropdownMenuItem<CustomLessonSort>>[
        DropdownMenuItem<CustomLessonSort>(
          value: CustomLessonSort.name,
          child: Text('Name'),
        ),
        DropdownMenuItem<CustomLessonSort>(
          value: CustomLessonSort.mostRecent,
          child: Text('Most Recent'),
        ),
      ],
      onChanged: onChanged == null
          ? null
          : (CustomLessonSort? sort) {
              if (sort != null) {
                onChanged!(sort);
              }
            },
    );
  }
}

class _VariantActions extends StatelessWidget {
  const _VariantActions({
    required this.controller,
    required this.onCreate,
    required this.onRename,
    required this.onDelete,
  });

  final PidController controller;
  final VoidCallback onCreate;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          tooltip: 'New Variant',
          onPressed: controller.canCreateVariant ? onCreate : null,
          icon: const Icon(Icons.add),
        ),
        IconButton(
          tooltip: 'Rename Variant',
          onPressed: controller.canRenameVariant ? onRename : null,
          icon: const Icon(Icons.edit),
        ),
        IconButton(
          tooltip: 'Delete Variant',
          onPressed: controller.canDeleteVariant ? onDelete : null,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }
}

enum _VariantAction { create, rename }

class _VariantNameDialog extends StatefulWidget {
  const _VariantNameDialog({required this.action, required this.initialName});

  final _VariantAction action;
  final String initialName;

  @override
  State<_VariantNameDialog> createState() => _VariantNameDialogState();
}

class _VariantNameDialogState extends State<_VariantNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.action == _VariantAction.create
            ? 'New Variant'
            : 'Rename Variant',
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Variant name'),
        onSubmitted: (String value) => Navigator.pop(context, value),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(
            widget.action == _VariantAction.create ? 'Create' : 'Rename',
          ),
        ),
      ],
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
