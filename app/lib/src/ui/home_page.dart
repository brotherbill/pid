import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../build_identity.dart';
import '../core/pid_exception.dart';
import '../custom_lesson_store.dart';
import '../models.dart';
import '../pid_controller.dart';
import '../project_name_rules.dart';
import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    required this.controller,
    required this.startupError,
    this.buildIdentity,
    super.key,
  });

  final PidController? controller;
  final PidException? startupError;
  final BuildIdentity? buildIdentity;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final TextEditingController _chapterController = TextEditingController(
    text: widget.controller?.chapter ?? '01',
  );
  final TextEditingController _filterController = TextEditingController();
  final TextEditingController _projectFilterController =
      TextEditingController();
  final TextEditingController _customFilterController = TextEditingController();
  final FocusNode _chapterFocusNode = FocusNode();
  final ScrollController _lessonScrollController = ScrollController();
  final ScrollController _projectScrollController = ScrollController();
  final GlobalKey _busyStackKey = GlobalKey();
  bool _preserveListsDuringSelection = false;
  bool _preserveListsDuringLaunch = false;
  bool _activityDetailsExpanded = false;
  String? _lastDiagnosticProjectId;
  LessonTab? _lastDiagnosticTab;
  Offset? _busyClickAnchor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chapterFocusNode.addListener(_handleChapterFocusChanged);
    _lastDiagnosticProjectId = widget.controller?.selectedProject?.id;
    _lastDiagnosticTab = widget.controller?.tab;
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
    _projectFilterController.dispose();
    _customFilterController.dispose();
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
      final String? selectedProjectId = widget.controller?.selectedProject?.id;
      final LessonTab? selectedTab = widget.controller?.tab;
      if (selectedProjectId != _lastDiagnosticProjectId ||
          selectedTab != _lastDiagnosticTab) {
        _activityDetailsExpanded = false;
        _lastDiagnosticProjectId = selectedProjectId;
        _lastDiagnosticTab = selectedTab;
      }
      if (!_chapterFocusNode.hasFocus) {
        _chapterController.text = widget.controller?.chapter ?? '01';
      }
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
    final Project? project = controller.activeSelectedProject;
    final Lesson? lesson = controller.selectedLesson;
    setState(() {
      _preserveListsDuringLaunch = true;
    });
    try {
      if (controller.tab == LessonTab.pidLessons &&
          project?.isOriginalProject == true &&
          controller.showOriginalEditingReminder) {
        final bool? checked = await _showOriginalEditingReminder();
        if (!mounted || checked == null) {
          return;
        }
        if (checked) {
          final bool saved = await controller.optOutOfOriginalEditingReminder();
          if (!saved) {
            return;
          }
        }
        if (!mounted) {
          return;
        }
        if (controller.tab != LessonTab.pidLessons ||
            controller.selectedLesson?.id != lesson?.id ||
            controller.selectedProject?.id != project?.id) {
          return;
        }
      }
      await controller.launchSelectedProject();
    } finally {
      if (mounted) {
        setState(() {
          _preserveListsDuringLaunch = false;
        });
      }
    }
  }

  Future<bool?> _showOriginalEditingReminder() {
    bool checked = false;
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) =>
            AlertDialog(
              title: const Text('Editing Original'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Original is a temporary workspace.'),
                  const SizedBox(height: 12),
                  const Text(
                    'You can freely edit, build, and debug Original.',
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'The next time you open Original, your changes will be '
                    'discarded\nand the original lesson files restored.',
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'To keep your changes, use New Program Variant.',
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: checked,
                    onChanged: (bool? value) {
                      setDialogState(() {
                        checked = value ?? false;
                      });
                    },
                    title: const Text(
                      "Got it. Don't show me this message again.",
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, checked),
                  child: const Text('Continue to VS Code'),
                ),
              ],
            ),
      ),
    );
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

  Future<void> _showProjectContextMenu(
    BuildContext context,
    PidController controller,
    Project project,
    Offset position, {
    required Future<void> Function(Project project) onSelect,
    required Future<void> Function() onOpen,
    required VoidCallback onCreate,
    required VoidCallback onRename,
    required VoidCallback onDelete,
  }) async {
    await onSelect(project);
    if (!context.mounted || !mounted || controller.busy) {
      return;
    }
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final String? action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        const PopupMenuItem<String>(
          value: 'open',
          child: Text('Open in VS Code'),
        ),
        const PopupMenuItem<String>(
          value: 'create',
          child: Text('New Program Variant'),
        ),
        if (!project.isOriginalProject) ...<PopupMenuEntry<String>>[
          const PopupMenuItem<String>(
            value: 'rename',
            child: Text('Rename Program Variant'),
          ),
          const PopupMenuItem<String>(
            value: 'delete',
            child: Text('Delete Program Variant'),
          ),
        ],
      ],
    );
    switch (action) {
      case 'open':
        await onOpen();
      case 'create':
        onCreate();
      case 'rename':
        if (!project.isOriginalProject) {
          onRename();
        }
      case 'delete':
        if (!project.isOriginalProject) {
          onDelete();
        }
      case null:
        break;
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
        title: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            const Text('PiD — Programming in D'),
            const SizedBox(width: 24),
            Builder(
              builder: (BuildContext context) {
                final TextStyle titleStyle = DefaultTextStyle.of(context).style;
                return Text(
                  widget.buildIdentity?.displayText ??
                      'Build identity unavailable',
                  style: titleStyle.copyWith(
                    fontSize: titleStyle.fontSize == null
                        ? 12
                        : titleStyle.fontSize! * 0.6,
                  ),
                );
              },
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Settings',
            onPressed: controller.busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext context) =>
                          SettingsPage(controller: controller),
                    ),
                  ),
            icon: const Icon(Icons.settings),
          ),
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
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: controller.busy
                      ? null
                      : () => controller.changeTab(LessonTab.myLessons),
                  style: _tabStyle(
                    context,
                    selected: controller.tab == LessonTab.myLessons,
                  ),
                  child: const Text('My Learning'),
                ),
                const SizedBox(width: 24),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: 80,
                      child: TextField(
                        controller: _chapterController,
                        focusNode: _chapterFocusNode,
                        enabled: !controller.busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: const <TextInputFormatter>[
                          _ChapterInputFormatter(),
                        ],
                        decoration: InputDecoration(
                          labelText: 'Chapter',
                          hintText: controller.tab == LessonTab.myLessons
                              ? '01–99'
                              : '01–90',
                          border: OutlineInputBorder(),
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _TextFieldClearButton(
                      controller: _chapterController,
                      tooltip: 'Clear chapter',
                      enabled: !controller.busy,
                    ),
                  ],
                ),
                if (controller.tab == LessonTab.pidLessons) ...<Widget>[
                  const SizedBox(width: 16),
                  OutlinedButton(
                    onPressed: controller.busy
                        ? null
                        : () => _changeChapter(_chapterController.text),
                    child: const Text('Refresh Chapter'),
                  ),
                ],
                if (controller.chapterTitle.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 16),
                  Flexible(
                    child: Text(
                      controller.chapterTitle,
                      key: const Key('chapter-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            if (controller.tab == LessonTab.myLessons) ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _customFilterController,
                      enabled: !controller.busy,
                      decoration: const InputDecoration(
                        labelText: 'Filter custom lessons',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: controller.changeCustomFilter,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TextFieldClearButton(
                    controller: _customFilterController,
                    tooltip: 'Clear custom lesson filter',
                    enabled: !controller.busy,
                    onCleared: () => controller.changeCustomFilter(''),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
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
                      builder: (BuildContext context, BoxConstraints constraints) {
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
                                (constraints.maxWidth - indicatorWidth).clamp(
                                  0,
                                  double.infinity,
                                ),
                              );
                        final double top = localAnchor == null
                            ? 0
                            : (localAnchor.dy + 12).clamp(
                                0,
                                (constraints.maxHeight - indicatorHeight).clamp(
                                  0,
                                  double.infinity,
                                ),
                              );
                        return Stack(
                          key: _busyStackKey,
                          children: <Widget>[
                            IgnorePointer(
                              ignoring: controller.busy,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: controller.tab == LessonTab.pidLessons
                                    ? <Widget>[
                                        Expanded(
                                          flex: 4,
                                          child: _LessonsPanel(
                                            controller: controller,
                                            scrollController:
                                                _lessonScrollController,
                                            filterController: _filterController,
                                            onFilterChanged:
                                                controller.changeFilter,
                                            onTapDown: _captureBusyClick,
                                            onSelect: (Lesson lesson) =>
                                                _selectLesson(
                                                  controller,
                                                  lesson,
                                                ),
                                            onFocus: (Lesson lesson) =>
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
                                            filterController:
                                                _projectFilterController,
                                            onFilterChanged:
                                                controller.changeProjectFilter,
                                            onTapDown: _captureBusyClick,
                                            onSelect: (Project project) =>
                                                _selectProject(
                                                  controller,
                                                  project,
                                                ),
                                            onOpen: () =>
                                                _launchSelectedProject(
                                                  controller,
                                                ),
                                            onFocus: (Project project) =>
                                                _selectProject(
                                                  controller,
                                                  project,
                                                ),
                                            onCreateVariant: () =>
                                                _showVariantNameDialog(
                                                  controller,
                                                  action: _VariantAction.create,
                                                ),
                                            onRenameVariant: () =>
                                                _showVariantNameDialog(
                                                  controller,
                                                  action: _VariantAction.rename,
                                                ),
                                            onDeleteVariant: () =>
                                                _confirmDeleteVariant(
                                                  controller,
                                                ),
                                            onContextMenu:
                                                (
                                                  BuildContext context,
                                                  Project project,
                                                  Offset position,
                                                ) => _showProjectContextMenu(
                                                  context,
                                                  controller,
                                                  project,
                                                  position,
                                                  onSelect: (Project project) =>
                                                      _selectProject(
                                                        controller,
                                                        project,
                                                      ),
                                                  onOpen: () =>
                                                      _launchSelectedProject(
                                                        controller,
                                                      ),
                                                  onCreate: () =>
                                                      _showVariantNameDialog(
                                                        controller,
                                                        action: _VariantAction
                                                            .create,
                                                      ),
                                                  onRename: () =>
                                                      _showVariantNameDialog(
                                                        controller,
                                                        action: _VariantAction
                                                            .rename,
                                                      ),
                                                  onDelete: () =>
                                                      _confirmDeleteVariant(
                                                        controller,
                                                      ),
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
                                            onSelect: (CustomLesson lesson) =>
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
                                                  action: _VariantAction.create,
                                                ),
                                            onRenameVariant: () =>
                                                _showVariantNameDialog(
                                                  controller,
                                                  action: _VariantAction.rename,
                                                ),
                                            onDeleteVariant: () =>
                                                _confirmDeleteVariant(
                                                  controller,
                                                ),
                                            onContextMenu:
                                                (
                                                  BuildContext context,
                                                  Project project,
                                                  Offset position,
                                                ) => _showProjectContextMenu(
                                                  context,
                                                  controller,
                                                  project,
                                                  position,
                                                  onSelect: (Project project) =>
                                                      _selectCustomProject(
                                                        controller,
                                                        project,
                                                      ),
                                                  onOpen: () =>
                                                      _launchSelectedProject(
                                                        controller,
                                                      ),
                                                  onCreate: () =>
                                                      _showVariantNameDialog(
                                                        controller,
                                                        action: _VariantAction
                                                            .create,
                                                      ),
                                                  onRename: () =>
                                                      _showVariantNameDialog(
                                                        controller,
                                                        action: _VariantAction
                                                            .rename,
                                                      ),
                                                  onDelete: () =>
                                                      _confirmDeleteVariant(
                                                        controller,
                                                      ),
                                                ),
                                            onOpen: () =>
                                                _launchSelectedProject(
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
                                      borderRadius: BorderRadius.circular(20),
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surface,
                                      child: const Center(
                                        child: SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            key: Key('lesson-selection-wait'),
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
                if (controller.tab == LessonTab.pidLessons &&
                    controller.selectedProject != null &&
                    controller.activityDiagnosticVisible &&
                    controller.activityDiagnostic != null) ...<Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: _ActivityDiagnosticPanel(
                        diagnostic: controller.activityDiagnostic!,
                        expanded: _activityDetailsExpanded,
                        onToggleDetails: () {
                          setState(() {
                            _activityDetailsExpanded =
                                !_activityDetailsExpanded;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (controller.tab == LessonTab.pidLessons &&
                    controller.selectedProject != null &&
                    controller.activityDiagnosticVisible &&
                    controller.activityDiagnostic == null) ...<Widget>[
                  _UnavailableActivityExplanation(
                    text: controller.restoreUnavailableDetails,
                  ),
                  const SizedBox(height: 8),
                ],
                if (controller.activeSelectedProject != null)
                  SelectableText(
                    controller.activeSelectedProject!.directory.path,
                    textAlign: TextAlign.right,
                  ),
                if (controller.tab == LessonTab.pidLessons &&
                    controller.activeSelectedProject?.isOriginal == true &&
                    controller.selectedProjectActivity ==
                        ProjectActivityState.active)
                  const SelectableText(
                    'Original project is not available for editing in VS Code.',
                    textAlign: TextAlign.right,
                  ),
                if (controller.activeSelectedProject != null)
                  const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: <Widget>[
                    if (controller.tab == LessonTab.pidLessons &&
                        controller.selectedProject != null &&
                        (!controller.canRestoreOriginal ||
                            controller.activityDiagnostic != null ||
                            controller.activityInspectionFailure != null) &&
                        !controller.busy) ...<Widget>[
                      IconButton(
                        tooltip: 'Why unavailable?',
                        onPressed: controller.showActivityDiagnostic,
                        icon: const Icon(Icons.info_outline),
                      ),
                    ],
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

  Future<void> _showVariantNameDialog(
    PidController controller, {
    required _VariantAction action,
  }) async {
    final Project? selected = controller.activeSelectedProject;
    final String? renamePrefix = action == _VariantAction.rename
        ? selected?.allocatedPrefix
        : null;
    String? prefix = renamePrefix;
    if (action == _VariantAction.create) {
      try {
        prefix = await controller.nextVariantPrefix();
      } on PidException catch (error) {
        controller.reportOperationFailure(error);
        return;
      }
    }
    if (!mounted) {
      return;
    }
    final String existingName = selected?.name ?? '';
    final bool hasRenamePrefix =
        renamePrefix != null &&
        (existingName.startsWith('$renamePrefix ') ||
            existingName.startsWith('${renamePrefix}_'));
    final String initialName = hasRenamePrefix
        ? existingName.substring(renamePrefix.length + 1)
        : existingName;
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _VariantNameDialog(
        action: action,
        initialName: action == _VariantAction.rename ? initialName : '',
        oldName: action == _VariantAction.rename ? existingName : null,
        prefix: prefix,
      ),
    );
    if (name != null && mounted) {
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
        title: const Text('Delete Program Variant'),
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
    ModalRoute<(String, String)>? dialogRoute;
    final (String, String)? names = await showDialog<(String, String)>(
      context: context,
      builder: (BuildContext context) {
        dialogRoute = ModalRoute.of<(String, String)>(context);
        return AlertDialog(
          title: const Text('New Custom Lesson'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: lessonController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Lesson name',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TextFieldClearButton(
                    controller: lessonController,
                    tooltip: 'Clear lesson name',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: projectController,
                      decoration: const InputDecoration(
                        labelText: 'Initial project name',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TextFieldClearButton(
                    controller: projectController,
                    tooltip: 'Clear initial project name',
                  ),
                ],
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
    if (dialogRoute != null) {
      await dialogRoute!.completed;
    }
    lessonController.dispose();
    projectController.dispose();
    if (names != null && mounted) {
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
    required this.onFocus,
    required this.filterController,
    required this.onFilterChanged,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset globalPosition) onTapDown;
  final Future<void> Function(Lesson lesson) onSelect;
  final Future<void> Function(Lesson lesson) onFocus;
  final TextEditingController filterController;
  final ValueChanged<String> onFilterChanged;

  @override
  State<_LessonsPanel> createState() => _LessonsPanelState();
}

class _LessonsPanelState extends State<_LessonsPanel> {
  static const double _lessonTileExtent = 78;

  final Map<String, GlobalKey> _lessonKeys = <String, GlobalKey>{};
  final Map<String, FocusNode> _lessonFocusNodes = <String, FocusNode>{};
  String? _focusedLessonId;
  bool _visibilityScheduled = false;

  GlobalKey _keyFor(Lesson lesson) {
    return _lessonKeys.putIfAbsent(lesson.id, GlobalKey.new);
  }

  @override
  void dispose() {
    for (final FocusNode node in _lessonFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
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
            SizedBox(
              height: 40,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${controller.availableLessons.length} '
                  '${controller.availableLessons.length == 1 ? 'Lesson' : 'Lessons'} '
                  'in Chapter ${controller.chapter}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerRight,
              child: _PaneFilter(
                controller: widget.filterController,
                label: 'Filter lessons',
                tooltip: 'Clear lesson filter',
                onChanged: widget.onFilterChanged,
                enabled: !controller.busy,
              ),
            ),
            const SizedBox(height: 2),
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
                          focusNode: _lessonFocusNodes.putIfAbsent(
                            lesson.id,
                            FocusNode.new,
                          ),
                          selected: selected,
                          selectedTileColor: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          selectedColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                          onFocusChange: (bool focused) {
                            setState(() {
                              _focusedLessonId = focused ? lesson.id : null;
                            });
                            if (focused &&
                                !controller.busy &&
                                controller.selectedLesson?.id != lesson.id) {
                              widget.onFocus(lesson);
                            }
                          },
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              width: selected || _focusedLessonId == lesson.id
                                  ? 3
                                  : 0,
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : _focusedLessonId == lesson.id
                                  ? Theme.of(context).colorScheme.tertiary
                                  : Colors.transparent,
                            ),
                          ),
                          leading: SizedBox(
                            width: 48,
                            child: Text(
                              '$lessonIndex',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 24),
                            ),
                          ),
                          title: Text(
                            lesson.displayName,
                            style: TextStyle(
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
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
    required this.onFocus,
    required this.onOpen,
    required this.onCreateVariant,
    required this.onRenameVariant,
    required this.onDeleteVariant,
    required this.onContextMenu,
    required this.filterController,
    required this.onFilterChanged,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset globalPosition) onTapDown;
  final Future<void> Function(Project project) onSelect;
  final Future<void> Function(Project project) onFocus;
  final Future<void> Function() onOpen;
  final VoidCallback onCreateVariant;
  final VoidCallback onRenameVariant;
  final VoidCallback onDeleteVariant;
  final Future<void> Function(
    BuildContext context,
    Project project,
    Offset position,
  )
  onContextMenu;
  final TextEditingController filterController;
  final ValueChanged<String> onFilterChanged;

  @override
  State<_ProjectsPanel> createState() => _ProjectsPanelState();
}

class _ProjectsPanelState extends State<_ProjectsPanel> {
  static const double _projectTileExtent = 78;
  static const Duration _doubleClickInterval = Duration(seconds: 1);

  final Map<String, GlobalKey> _projectKeys = <String, GlobalKey>{};
  final Map<String, FocusNode> _projectFocusNodes = <String, FocusNode>{};
  final FocusNode _panelFocusNode = FocusNode();
  String? _focusedProjectId;
  bool _visibilityScheduled = false;
  Project? _lastClickedProject;
  Offset? _lastClickPosition;
  DateTime? _lastClickTime;
  Project? _doubleClickTarget;

  GlobalKey _keyFor(Project project) {
    return _projectKeys.putIfAbsent(project.id, GlobalKey.new);
  }

  FocusNode _focusNodeFor(Project project) => _projectFocusNodes.putIfAbsent(
    project.id,
    () => FocusNode(
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            widget.controller.selectedProject?.id == project.id &&
            widget.controller.canLaunch) {
          widget.onOpen();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    ),
  );

  @override
  void dispose() {
    for (final FocusNode node in _projectFocusNodes.values) {
      node.dispose();
    }
    _panelFocusNode.dispose();
    super.dispose();
  }

  void _scheduleSelectionVisibility() {
    if (_visibilityScheduled || widget.controller.filteredProjects.isEmpty) {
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
    final List<Project> projects = widget.controller.filteredProjects;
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

  void _handlePointerDown(PointerDownEvent event, Project project) {
    widget.onTapDown(event.position);
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    final DateTime now = DateTime.now();
    final bool isDoubleClick =
        _lastClickedProject != null &&
        _lastClickTime != null &&
        _lastClickPosition != null &&
        now.difference(_lastClickTime!) <= _doubleClickInterval &&
        (event.position - _lastClickPosition!).distance <= 8;
    _doubleClickTarget = isDoubleClick ? _lastClickedProject : null;
    _lastClickedProject = project;
    _lastClickPosition = event.position;
    _lastClickTime = now;
  }

  Future<void> _handleTap(Project project) async {
    final Project? doubleClickTarget = _doubleClickTarget;
    _doubleClickTarget = null;
    if (doubleClickTarget != null) {
      if (widget.controller.selectedProject?.id != doubleClickTarget.id) {
        await widget.onSelect(doubleClickTarget);
      }
      if (mounted &&
          widget.controller.selectedProject?.id == doubleClickTarget.id) {
        await widget.onOpen();
      }
      return;
    }
    await widget.onSelect(project);
  }

  @override
  Widget build(BuildContext context) {
    final PidController controller = widget.controller;
    final List<Project> projects = controller.filteredProjects;
    _scheduleSelectionVisibility();
    return Focus(
      focusNode: _panelFocusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        final Project? selected = controller.selectedProject;
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            selected != null &&
            _projectFocusNodes[selected.id]?.hasFocus == true &&
            controller.canLaunch) {
          widget.onOpen();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                height: 40,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '${controller.availableProjects.length} '
                        '${controller.availableProjects.length == 1 ? 'Project' : 'Projects'} '
                        'for ${controller.selectedLesson?.displayName ?? 'lesson'}',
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
              ),
              const SizedBox(height: 2),
              _PaneFilter(
                controller: widget.filterController,
                label: 'Filter projects',
                tooltip: 'Clear project filter',
                onChanged: widget.onFilterChanged,
                enabled: !controller.busy,
              ),
              const SizedBox(height: 2),
              if (projects.isEmpty)
                const Expanded(
                  child: Center(
                    child: SelectableText(
                      'Select a lesson to prepare its sandbox.',
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    controller: widget.scrollController,
                    itemExtent: _projectTileExtent,
                    itemCount: projects.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Project project = projects[index];
                      final bool selected =
                          controller.selectedProject?.id == project.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Listener(
                          onPointerDown: (PointerDownEvent event) {
                            _handlePointerDown(event, project);
                            if ((event.buttons & kSecondaryMouseButton) != 0) {
                              widget.onContextMenu(
                                context,
                                project,
                                event.position,
                              );
                            }
                          },
                          child: CallbackShortcuts(
                            bindings: <ShortcutActivator, VoidCallback>{
                              const SingleActivator(
                                LogicalKeyboardKey.enter,
                              ): () {
                                if (controller.selectedProject?.id ==
                                        project.id &&
                                    controller.canLaunch) {
                                  widget.onOpen();
                                }
                              },
                            },
                            child: ListTile(
                              key: _keyFor(project),
                              focusNode: _focusNodeFor(project),
                              selected: selected,
                              selectedTileColor: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              selectedColor: Theme.of(context)
                                  .colorScheme
                                  .onSecondaryContainer,
                              onFocusChange: (bool focused) {
                                setState(() {
                                  _focusedProjectId = focused
                                      ? project.id
                                      : null;
                                });
                                if (focused &&
                                    !controller.busy &&
                                    controller.selectedProject?.id !=
                                        project.id) {
                                  widget.onFocus(project);
                                }
                              },
                              focusColor: Theme.of(context)
                                  .colorScheme
                                  .tertiaryContainer,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                                side: BorderSide(
                                  width:
                                      selected ||
                                          _focusedProjectId == project.id
                                      ? 3
                                      : 0,
                                  color: selected
                                      ? Theme.of(context).colorScheme.primary
                                      : _focusedProjectId == project.id
                                      ? Theme.of(context).colorScheme.tertiary
                                      : Colors.transparent,
                                ),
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
                                project.isOriginal
                                    ? 'Original'
                                    : project.displayName,
                                style: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                              subtitle: Text(
                                project.isOriginal
                                    ? 'Want to keep your edits? Create a new project. Original resets on next open.'
                                    : 'Variant · ${project.createdAt.toLocal().toIso8601String()}',
                              ),
                              onTap: () => _handleTap(project),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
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
                    '${widget.controller.availableCustomLessons.length} Custom Learning',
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
    required this.onContextMenu,
    required this.onOpen,
  });

  final PidController controller;
  final ScrollController scrollController;
  final void Function(Offset) onTapDown;
  final Future<void> Function(Project) onSelect;
  final Future<void> Function() onOpen;
  final VoidCallback onCreateVariant;
  final VoidCallback onRenameVariant;
  final VoidCallback onDeleteVariant;
  final Future<void> Function(
    BuildContext context,
    Project project,
    Offset position,
  )
  onContextMenu;

  @override
  State<_CustomProjectsPanel> createState() => _CustomProjectsPanelState();
}

class _CustomProjectsPanelState extends State<_CustomProjectsPanel> {
  static const Duration _doubleClickInterval = Duration(seconds: 1);

  final Map<String, GlobalKey> _keys = <String, GlobalKey>{};
  bool _scheduled = false;
  Project? _lastClickedProject;
  Offset? _lastClickPosition;
  DateTime? _lastClickTime;
  Project? _doubleClickTarget;

  void _handlePointerDown(PointerDownEvent event, Project project) {
    widget.onTapDown(event.position);
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    final DateTime now = DateTime.now();
    final bool isDoubleClick =
        _lastClickedProject != null &&
        _lastClickTime != null &&
        _lastClickPosition != null &&
        now.difference(_lastClickTime!) <= _doubleClickInterval &&
        (event.position - _lastClickPosition!).distance <= 8;
    _doubleClickTarget = isDoubleClick ? _lastClickedProject : null;
    _lastClickedProject = project;
    _lastClickPosition = event.position;
    _lastClickTime = now;
  }

  Future<void> _handleTap(Project project) async {
    final Project? doubleClickTarget = _doubleClickTarget;
    _doubleClickTarget = null;
    if (doubleClickTarget != null) {
      if (widget.controller.selectedCustomProject?.id != doubleClickTarget.id) {
        await widget.onSelect(doubleClickTarget);
      }
      if (mounted &&
          widget.controller.selectedCustomProject?.id == doubleClickTarget.id) {
        await widget.onOpen();
      }
      return;
    }
    await widget.onSelect(project);
  }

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
                          onPointerDown: (PointerDownEvent event) {
                            _handlePointerDown(event, project);
                            if ((event.buttons & kSecondaryMouseButton) != 0) {
                              widget.onContextMenu(
                                context,
                                project,
                                event.position,
                              );
                            }
                          },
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
                              project.isOriginalProject
                                  ? 'Original'
                                  : project.displayName,
                            ),
                            subtitle: Text(
                              project.isOriginalProject
                                  ? 'Protected Original'
                                  : 'Variant · ${project.createdAt.toLocal().toIso8601String()}',
                            ),
                            onTap: () => _handleTap(project),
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
    final Project? selected = controller.activeSelectedProject;
    final String selectedSource = selected == null
        ? 'No project selected'
        : selected.isOriginal
        ? 'Original'
        : selected.displayName;
    return SizedBox(
      height: 40,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (selected != null)
            IconButton(
              tooltip: 'New Program Variant\nbased on $selectedSource',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              onPressed: controller.canCreateVariant ? onCreate : null,
              icon: const Icon(Icons.add),
            ),
          if (selected != null && !selected.isOriginal) ...<Widget>[
            IconButton(
              tooltip: 'Rename Program Variant',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              onPressed: controller.canRenameVariant ? onRename : null,
              icon: const Icon(Icons.edit),
            ),
            IconButton(
              tooltip: 'Delete Program Variant\nDelete ${selected.displayName}',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              onPressed: controller.canDeleteVariant ? onDelete : null,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaneFilter extends StatelessWidget {
  const _PaneFilter({
    required this.controller,
    required this.label,
    required this.tooltip,
    required this.onChanged,
    required this.enabled,
  });

  final TextEditingController controller;
  final String label;
  final String tooltip;
  final ValueChanged<String> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SizedBox(
        height: 40,
        child: Row(
          key: Key('$label-control'),
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: controller,
                enabled: enabled,
                decoration: InputDecoration(
                  labelText: label,
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                ),
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 4),
            _TextFieldClearButton(
              controller: controller,
              tooltip: tooltip,
              enabled: enabled,
              onCleared: () => onChanged(''),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextFieldClearButton extends StatelessWidget {
  const _TextFieldClearButton({
    required this.controller,
    required this.tooltip,
    this.enabled = true,
    this.onCleared,
  });

  final TextEditingController controller;
  final String tooltip;
  final bool enabled;
  final VoidCallback? onCleared;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      onPressed: enabled
          ? () {
              controller.clear();
              onCleared?.call();
            }
          : null,
      icon: const Icon(Icons.close),
    );
  }
}

class _ChapterInputFormatter extends TextInputFormatter {
  const _ChapterInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length > 2 ||
        newValue.text.codeUnits.any((int unit) => unit < 0x30 || unit > 0x39)) {
      return oldValue;
    }
    return newValue;
  }
}

enum _VariantAction { create, rename }

class _VariantNameDialog extends StatefulWidget {
  const _VariantNameDialog({
    required this.action,
    required this.initialName,
    required this.prefix,
    this.oldName,
  });

  final _VariantAction action;
  final String initialName;
  final String? oldName;
  final String? prefix;

  @override
  State<_VariantNameDialog> createState() => _VariantNameDialogState();
}

class _VariantNameDialogState extends State<_VariantNameDialog> {
  static const double contentWidth = 545;

  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  String _submittedName(String value) =>
      ProjectNameRules.trimTrailingSpaces(value);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int? maximumLength = widget.prefix == null
        ? null
        : ProjectNameRules.maximumDescriptionLength(widget.prefix!.length);
    return AlertDialog(
      title: Text(
        widget.action == _VariantAction.create
            ? 'New Program Variant'
            : 'Rename Program Variant',
      ),
      content: SizedBox(
        width: contentWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (widget.oldName != null) ...<Widget>[
              SelectableText('Old name: ${widget.oldName}'),
              const SizedBox(height: 12),
            ],
            if (widget.prefix != null) ...<Widget>[
              Row(
                children: <Widget>[
                  const Text('New name: '),
                  Text('${widget.prefix} '),
                ],
              ),
              const SizedBox(height: 4),
            ],
            Row(
              children: <Widget>[
                SizedBox(
                  width: 475,
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(fontFamily: 'JetBrains Mono'),
                    inputFormatters: maximumLength == null
                        ? null
                        : <TextInputFormatter>[
                            _ProjectDescriptionInputFormatter(
                              maximumLength: maximumLength,
                              allowSpaces: true,
                              rejectConsecutiveSpaces:
                                  widget.action == _VariantAction.rename,
                            ),
                          ],
                    decoration: const InputDecoration(
                      labelText: 'Descriptive name',
                    ),
                    onSubmitted: (String value) =>
                        Navigator.pop(context, _submittedName(value)),
                  ),
                ),
                const SizedBox(width: 8),
                _TextFieldClearButton(
                  controller: _controller,
                  tooltip: 'Clear variant name',
                ),
              ],
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _submittedName(_controller.text)),
          child: Text(
            widget.action == _VariantAction.create ? 'Create' : 'Rename',
          ),
        ),
      ],
    );
  }
}

class _ProjectDescriptionInputFormatter extends TextInputFormatter {
  const _ProjectDescriptionInputFormatter({
    required this.maximumLength,
    required this.allowSpaces,
    required this.rejectConsecutiveSpaces,
  });

  final int maximumLength;
  final bool allowSpaces;
  final bool rejectConsecutiveSpaces;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (rejectConsecutiveSpaces &&
        oldValue.selection.isValid &&
        !oldValue.selection.isCollapsed) {
      final String deleted = oldValue.text.replaceRange(
        oldValue.selection.start,
        oldValue.selection.end,
        '',
      );
      if (newValue.text == deleted) {
        final int boundary = oldValue.selection.start;
        if (boundary > 0 &&
            boundary < deleted.length &&
            deleted[boundary - 1] == ' ' &&
            deleted[boundary] == ' ') {
          return TextEditingValue(
            text: deleted.replaceRange(boundary - 1, boundary + 1, ' '),
            selection: TextSelection.collapsed(offset: boundary),
          );
        }
      }
    }
    if (newValue.text.length > maximumLength ||
        !_isValidDescriptiveText(newValue.text)) {
      return oldValue;
    }
    return newValue;
  }

  bool _isValidDescriptiveText(String value) {
    if (value.isEmpty) {
      return true;
    }
    if (!ProjectNameRules.isAsciiLetter(value.codeUnitAt(0)) &&
        value.codeUnitAt(0) != 0x2d) {
      return false;
    }
    if (allowSpaces) {
      if (rejectConsecutiveSpaces && value.contains('  ')) {
        return false;
      }
      try {
        // Validate other editing rules without rejecting intermediate hyphens.
        ProjectNameRules.validateDescriptiveName(
          ProjectNameRules.trimTrailingSpaces(value.replaceAll('-', 'A')),
          prefixLength: 1,
        );
        return true;
      } on PidException {
        return false;
      }
    }
    return value.codeUnits
        .skip(1)
        .every(
          (int unit) =>
              ProjectNameRules.isAsciiLetter(unit) ||
              (unit >= 0x30 && unit <= 0x39) ||
              unit == 0x5f,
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

class _ActivityDiagnosticPanel extends StatelessWidget {
  const _ActivityDiagnosticPanel({
    required this.diagnostic,
    required this.expanded,
    required this.onToggleDetails,
  });

  final ProjectActivityDiagnostic diagnostic;
  final bool expanded;
  final VoidCallback onToggleDetails;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SelectableText(
            '${diagnostic.code} - ${diagnostic.classification.name}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 4),
          SelectableText(diagnostic.summary),
          if (expanded && diagnostic.details.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            SelectableText(diagnostic.details),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onToggleDetails,
              child: Text(expanded ? 'Collapse Details' : 'Expand Details'),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnavailableActivityExplanation extends StatelessWidget {
  const _UnavailableActivityExplanation({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SelectableText(text),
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
