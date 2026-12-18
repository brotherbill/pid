import 'package:material_ui/material_ui.dart';

import 'core/pid_exception.dart';
import 'custom_lesson_store.dart';
import 'lesson_repository.dart';
import 'models.dart';
import 'project_store.dart';
import 'repository_locator.dart';
import 'settings_repository.dart';
import 'vscode_integration.dart';

enum _RestoreWorkflowState { idle, restoring, opening }

enum LessonTab { pidLessons, myLessons }

class PidController extends ChangeNotifier {
  PidController({
    required this.lessons,
    required this.settings,
    required this.projects,
    required this.customLessons,
    required this.vsCode,
  });

  factory PidController.fromEnvironment() {
    final String repositoryRoot = const RepositoryLocator().locate();
    return PidController(
      lessons: LessonRepository(repositoryRoot),
      settings: FileSettingsRepository.forCurrentUser(),
      projects: ProjectStore(repositoryRoot),
      customLessons: CustomLessonStore(repositoryRoot),
      vsCode: VsCodeIntegration(),
    );
  }

  final LessonRepository lessons;
  final SettingsRepository settings;
  final ProjectStore projects;
  final CustomLessonStore customLessons;
  final VsCodeIntegration vsCode;

  LessonTab tab = LessonTab.pidLessons;
  String chapter = '01';
  String filter = '';
  String customFilter = '';
  CustomLessonSort customLessonSort = CustomLessonSort.name;
  CustomLessonSort customProjectSort = CustomLessonSort.name;
  List<Lesson> availableLessons = <Lesson>[];
  List<Project> availableProjects = <Project>[];
  List<CustomLesson> availableCustomLessons = <CustomLesson>[];
  List<Project> availableCustomProjects = <Project>[];
  Lesson? selectedLesson;
  Project? selectedProject;
  CustomLesson? selectedCustomLesson;
  Project? selectedCustomProject;
  ToolStatus? toolStatus;
  String? error;
  String? status;
  String? restoreFailure;
  bool busy = true;
  ProjectActivityState selectedProjectActivity = ProjectActivityState.unknown;
  ProjectActivityState selectedCustomProjectActivity =
      ProjectActivityState.unknown;
  _RestoreWorkflowState _restoreState = _RestoreWorkflowState.idle;
  int _lessonSelectionGeneration = 0;
  int _customLessonSelectionGeneration = 0;

  List<Lesson> get filteredLessons =>
      lessons.filterLessons(availableLessons, filter);

  List<CustomLesson> get filteredCustomLessons {
    final String normalized = customFilter.trim().toLowerCase();
    if (normalized.isEmpty) {
      return availableCustomLessons;
    }
    return availableCustomLessons
        .where(
          (CustomLesson lesson) =>
              lesson.name.toLowerCase().contains(normalized),
        )
        .toList();
  }

  Project? get activeSelectedProject =>
      tab == LessonTab.pidLessons ? selectedProject : selectedCustomProject;

  bool get canLaunch =>
      !busy &&
      activeSelectedProject != null &&
      toolStatus != null &&
      toolStatus!.isReady;

  bool get canCreateVariant => !busy && activeSelectedProject != null;

  bool get canRenameVariant =>
      !busy &&
      activeSelectedProject != null &&
      !activeSelectedProject!.isOriginal;

  bool get canDeleteVariant =>
      !busy &&
      activeSelectedProject != null &&
      !activeSelectedProject!.isOriginal;

  bool get canDeleteCustomLesson =>
      tab == LessonTab.myLessons && !busy && selectedCustomLesson != null;

  bool get isRestoringOriginal =>
      _restoreState == _RestoreWorkflowState.restoring;

  String? get restoreProgress {
    if (_restoreState == _RestoreWorkflowState.restoring) {
      return 'Restoring original lesson…\nPlease wait.';
    }
    if (_restoreState == _RestoreWorkflowState.opening) {
      return 'Lesson restored successfully.\nOpening in VS Code…';
    }
    return null;
  }

  bool get canRestoreOriginal =>
      !busy &&
      selectedProject?.kind == ProjectKind.definitive &&
      selectedProjectActivity == ProjectActivityState.inactive &&
      toolStatus != null &&
      toolStatus!.isReady;

  Future<void> initialize() async {
    busy = true;
    error = null;
    notifyListeners();

    try {
      chapter = await settings.loadSelectedChapter();
      customLessonSort = await settings.loadCustomLessonSort();
      customProjectSort = await settings.loadCustomProjectSort();
      await _loadChapter();
      await _loadCustomLessons();
      await refreshTools();
      status = 'Chapter $chapter loaded.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> changeChapter(String value) async {
    final String? canonical = FileSettingsRepository.canonicalizeChapter(value);
    if (canonical == null) {
      error = FileSettingsRepository.validationMessage;
      notifyListeners();
      return false;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    try {
      chapter = canonical;
      await settings.saveSelectedChapter(chapter);
      await _loadChapter();
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
    return true;
  }

  void changeFilter(String value) {
    filter = value;
    notifyListeners();
  }

  void changeCustomFilter(String value) {
    customFilter = value;
    notifyListeners();
  }

  void changeTab(LessonTab value) {
    if (tab == value) {
      return;
    }
    tab = value;
    error = null;
    status = null;
    notifyListeners();
  }

  Future<void> selectLesson(Lesson lesson) async {
    final int generation = ++_lessonSelectionGeneration;
    busy = true;
    selectedLesson = lesson;
    selectedProject = null;
    availableProjects = <Project>[];
    error = null;
    status = null;
    notifyListeners();

    try {
      final Project definitive = await projects.ensureDefinitiveSandbox(lesson);
      final List<Project> discovered = await projects.discoverProjects(lesson);
      if (generation != _lessonSelectionGeneration ||
          selectedLesson?.id != lesson.id) {
        return;
      }
      availableProjects = discovered;
      selectedProject = availableProjects.firstWhere(
        (Project project) => project.id == definitive.id,
        orElse: () => definitive,
      );
      await _refreshSelectedProjectActivity();
      status = 'Definitive sandbox is ready.';
    } catch (caught) {
      if (generation == _lessonSelectionGeneration) {
        _setFailure(caught);
      }
    } finally {
      if (generation == _lessonSelectionGeneration) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> selectProject(Project project) async {
    busy = true;
    try {
      await navigateToProject(project);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> selectCustomLesson(CustomLesson lesson) async {
    final int generation = ++_customLessonSelectionGeneration;
    busy = true;
    selectedCustomLesson = lesson;
    selectedCustomProject = null;
    availableCustomProjects = <Project>[];
    error = null;
    status = null;
    notifyListeners();

    try {
      final List<Project> discovered = await customLessons.discoverProjects(
        lesson,
        sortBy: customProjectSort,
      );
      if (generation != _customLessonSelectionGeneration ||
          selectedCustomLesson?.id != lesson.id) {
        return;
      }
      availableCustomProjects = discovered;
      selectedCustomProject = availableCustomProjects.firstOrNull;
      await _refreshSelectedCustomProjectActivity();
    } catch (caught) {
      if (generation == _customLessonSelectionGeneration) {
        _setFailure(caught);
      }
    } finally {
      if (generation == _customLessonSelectionGeneration) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> selectCustomProject(Project project) async {
    busy = true;
    selectedCustomProject = project;
    selectedCustomProjectActivity = ProjectActivityState.unknown;
    error = null;
    status = null;
    notifyListeners();
    try {
      await _refreshSelectedCustomProjectActivity();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> createVariant(String name) async {
    final Project? source = activeSelectedProject;
    if (source == null || busy) {
      return;
    }
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      final Project created;
      if (tab == LessonTab.pidLessons) {
        final ToolStatus? tools = toolStatus;
        if (tools == null || !tools.isReady) {
          throw PidException(
            'VS Code cannot be configured yet.',
            tools?.problemMessage ?? 'Tool detection has not completed.',
          );
        }
        created = await projects.createVariant(
          source,
          name,
          prepareProject: (Project project) =>
              vsCode.generateConfiguration(project, tools),
        );
        final Lesson? lesson = selectedLesson;
        if (lesson != null) {
          availableProjects = await projects.discoverProjects(lesson);
          selectedProject = availableProjects.firstWhere(
            (Project project) => project.id == created.id,
          );
        }
      } else {
        final ToolStatus? tools = toolStatus;
        if (tools == null || !tools.isReady) {
          throw PidException(
            'VS Code cannot be configured yet.',
            tools?.problemMessage ?? 'Tool detection has not completed.',
          );
        }
        created = await customLessons.createVariant(
          source,
          name,
          prepareProject: (Project project) =>
              vsCode.generateConfiguration(project, tools),
        );
        await _reloadSelectedCustomLesson(preferredProjectId: created.id);
      }
      status = 'Created variant ${created.name}.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> renameVariant(String name) async {
    final Project? selected = activeSelectedProject;
    if (selected == null || busy) {
      return;
    }
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      final Project renamed;
      if (tab == LessonTab.pidLessons) {
        renamed = await projects.renameProject(selected, name);
        final Lesson? lesson = selectedLesson;
        if (lesson != null) {
          availableProjects = await projects.discoverProjects(lesson);
          selectedProject = availableProjects.firstWhere(
            (Project project) => project.id == renamed.id,
          );
        }
      } else {
        renamed = await customLessons.renameProject(selected, name);
        await _reloadSelectedCustomLesson(preferredProjectId: renamed.id);
      }
      status = 'Renamed variant to ${renamed.name}.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> deleteVariant() async {
    final Project? selected = activeSelectedProject;
    if (selected == null || busy) {
      return;
    }
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      if (tab == LessonTab.pidLessons) {
        await projects.deleteProject(selected);
        final Lesson? lesson = selectedLesson;
        if (lesson != null) {
          availableProjects = await projects.discoverProjects(lesson);
          selectedProject = availableProjects.firstOrNull;
        }
      } else {
        await customLessons.deleteProject(selected);
        await _reloadSelectedCustomLesson();
      }
      status = 'Deleted variant ${selected.name}.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> navigateToProject(Project project) async {
    selectedProject = project;
    selectedProjectActivity = ProjectActivityState.unknown;
    status = null;
    notifyListeners();
    try {
      await _refreshSelectedProjectActivity();
    } finally {
      if (selectedProject?.id == project.id) {
        notifyListeners();
      }
    }
  }

  Future<void> launchSelectedProject() async {
    if (tab == LessonTab.myLessons) {
      await _launchSelectedCustomProject();
      return;
    }
    final Project? project = selectedProject;
    if (project == null || busy) {
      return;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    try {
      await vsCode.launch(project, tools: toolStatus);
      selectedProjectActivity = ProjectActivityState.active;
      status = 'Opened ${project.name} in a new VS Code window.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _launchSelectedCustomProject() async {
    final Project? project = selectedCustomProject;
    if (project == null || busy) {
      return;
    }
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      await vsCode.launch(project, tools: toolStatus);
      await customLessons.recordOpened(project);
      selectedCustomProjectActivity = ProjectActivityState.active;
      await _reloadCustomLessons(preferredLessonId: project.originLessonId);
      await _reloadSelectedCustomLesson(preferredProjectId: project.id);
      status = 'Opened ${project.name} in a new VS Code window.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> createCustomLesson(String lessonName, String projectName) async {
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      final ToolStatus? tools = toolStatus;
      if (tools == null || !tools.isReady) {
        throw PidException(
          'VS Code cannot be configured yet.',
          tools?.problemMessage ?? 'Tool detection has not completed.',
        );
      }
      final CustomLesson created = await customLessons.createLesson(
        lessonName,
        projectName,
        prepareProject: (Project project) =>
            vsCode.generateConfiguration(project, tools),
      );
      tab = LessonTab.myLessons;
      await _reloadCustomLessons(preferredLessonId: created.id);
      await _reloadSelectedCustomLesson(
        preferredProjectId: created.firstProject?.id,
      );
      status = 'Created ${created.name}.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> deleteCustomLesson() async {
    final CustomLesson? lesson = selectedCustomLesson;
    if (lesson == null || busy) {
      return;
    }
    busy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      await customLessons.deleteLesson(lesson);
      await _reloadCustomLessons();
      await _reloadSelectedCustomLesson();
      status = 'Deleted ${lesson.name}.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> changeCustomLessonSort(CustomLessonSort value) async {
    customLessonSort = value;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await settings.saveCustomLessonSort(value);
      await _reloadCustomLessons(preferredLessonId: selectedCustomLesson?.id);
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> changeCustomProjectSort(CustomLessonSort value) async {
    customProjectSort = value;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await settings.saveCustomProjectSort(value);
      await _reloadSelectedCustomLesson(
        preferredProjectId: selectedCustomProject?.id,
      );
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> restoreOriginalAndOpen() async {
    final Project? selected = selectedProject;
    final Lesson? lesson = selectedLesson;
    final ToolStatus? tools = toolStatus;
    if (!canRestoreOriginal ||
        selected == null ||
        lesson == null ||
        tools == null) {
      return;
    }

    busy = true;
    error = null;
    restoreFailure = null;
    status = null;
    _restoreState = _RestoreWorkflowState.restoring;
    notifyListeners();

    Project? restored;
    try {
      restored = await projects.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (Project stagedProject) =>
            vsCode.generateConfiguration(stagedProject, tools),
      );
      availableProjects = await projects.discoverProjects(lesson);
      selectedProject = restored;
      selectedProjectActivity = ProjectActivityState.inactive;
      _restoreState = _RestoreWorkflowState.opening;
      status = 'Lesson restored successfully.\nOpening in VS Code…';
      notifyListeners();
      await vsCode.launch(restored, tools: tools);
      selectedProjectActivity = ProjectActivityState.active;
    } catch (caught) {
      if (restored == null) {
        if (caught is RestoreException && !caught.sandboxUnchanged) {
          restoreFailure =
              'Restore failed.\n'
              'Recovery problem: your sandbox could not be proven unchanged.\n'
              'Details: ${_errorDetail(caught)}';
        } else {
          restoreFailure =
              'Restore failed.\n'
              'Your sandbox is unchanged.\n'
              'Details: ${_errorDetail(caught)}';
        }
      } else {
        error =
            'Lesson restored successfully.\n'
            'VS Code could not be opened.\n'
            'Details: ${_errorDetail(caught)}';
      }
    } finally {
      _restoreState = _RestoreWorkflowState.idle;
      busy = false;
      notifyListeners();
    }
  }

  void dismissRestoreFailure() {
    restoreFailure = null;
    notifyListeners();
  }

  Future<void> refreshTools() async {
    toolStatus = await vsCode.inspectTools();
    if (toolStatus != null && !toolStatus!.isReady) {
      error = toolStatus!.problemMessage;
    }
  }

  Future<void> refreshToolsFromUser() async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await refreshTools();
      await _refreshSelectedProjectActivity();
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void showChapterError() {
    error = FileSettingsRepository.validationMessage;
    notifyListeners();
  }

  Future<void> _refreshSelectedProjectActivity() async {
    final Project? project = selectedProject;
    selectedProjectActivity = ProjectActivityState.unknown;
    if (project == null) {
      return;
    }
    try {
      final ProjectActivityState activity = await projects.inspectActivity(
        project,
      );
      if (selectedProject?.id == project.id) {
        selectedProjectActivity = activity;
      }
    } catch (caught) {
      if (selectedProject?.id == project.id) {
        selectedProjectActivity = ProjectActivityState.unknown;
        error =
            'Project activity could not be determined. Details: ${_errorDetail(caught)}';
      }
    }
  }

  Future<void> _refreshSelectedCustomProjectActivity() async {
    final Project? project = selectedCustomProject;
    selectedCustomProjectActivity = ProjectActivityState.unknown;
    if (project == null) {
      return;
    }
    try {
      final ProjectActivityState activity = await projects.inspectActivity(
        project,
      );
      if (selectedCustomProject?.id == project.id) {
        selectedCustomProjectActivity = activity;
      }
    } catch (caught) {
      if (selectedCustomProject?.id == project.id) {
        selectedCustomProjectActivity = ProjectActivityState.unknown;
        error =
            'Project activity could not be determined. Details: ${_errorDetail(caught)}';
      }
    }
  }

  Future<void> _loadChapter() async {
    availableLessons = lessons.discoverLessons(chapter);
    selectedLesson = null;
    selectedProject = null;
    availableProjects = <Project>[];
    filter = '';
    if (availableLessons.isNotEmpty) {
      await selectLesson(availableLessons.first);
    }
  }

  Future<void> _loadCustomLessons() async {
    await _reloadCustomLessons();
    await _reloadSelectedCustomLesson();
  }

  Future<void> _reloadCustomLessons({String? preferredLessonId}) async {
    final String? previousId = preferredLessonId ?? selectedCustomLesson?.id;
    availableCustomLessons = await customLessons.discoverLessons(
      sortBy: customLessonSort,
    );
    selectedCustomLesson = availableCustomLessons
        .cast<CustomLesson?>()
        .firstWhere(
          (CustomLesson? lesson) => lesson?.id == previousId,
          orElse: () => availableCustomLessons.firstOrNull,
        );
    if (selectedCustomLesson == null) {
      availableCustomProjects = <Project>[];
      selectedCustomProject = null;
    }
  }

  Future<void> _reloadSelectedCustomLesson({String? preferredProjectId}) async {
    final CustomLesson? lesson = selectedCustomLesson;
    if (lesson == null) {
      return;
    }
    final String? previousId = preferredProjectId ?? selectedCustomProject?.id;
    availableCustomProjects = await customLessons.discoverProjects(
      lesson,
      sortBy: customProjectSort,
    );
    selectedCustomProject = availableCustomProjects.cast<Project?>().firstWhere(
      (Project? project) => project?.id == previousId,
      orElse: () => availableCustomProjects.firstOrNull,
    );
    await _refreshSelectedCustomProjectActivity();
  }

  void _setFailure(Object caught) {
    error = caught is PidException ? caught.toString() : caught.toString();
  }

  String _errorDetail(Object caught) {
    if (caught is PidException) {
      return caught.detail == null
          ? caught.message
          : '${caught.message} ${caught.detail}';
    }
    return caught.toString();
  }
}
