import 'package:material_ui/material_ui.dart';

import 'core/pid_exception.dart';
import 'lesson_repository.dart';
import 'models.dart';
import 'project_store.dart';
import 'repository_locator.dart';
import 'settings_repository.dart';
import 'vscode_integration.dart';

enum _RestoreWorkflowState { idle, restoring, opening }

class PidController extends ChangeNotifier {
  PidController({
    required this.lessons,
    required this.settings,
    required this.projects,
    required this.vsCode,
  });

  factory PidController.fromEnvironment() {
    final String repositoryRoot = const RepositoryLocator().locate();
    return PidController(
      lessons: LessonRepository(repositoryRoot),
      settings: FileSettingsRepository.forCurrentUser(),
      projects: ProjectStore(repositoryRoot),
      vsCode: VsCodeIntegration(),
    );
  }

  final LessonRepository lessons;
  final SettingsRepository settings;
  final ProjectStore projects;
  final VsCodeIntegration vsCode;

  String chapter = '01';
  String filter = '';
  List<Lesson> availableLessons = <Lesson>[];
  List<Project> availableProjects = <Project>[];
  Lesson? selectedLesson;
  Project? selectedProject;
  ToolStatus? toolStatus;
  String? error;
  String? status;
  String? restoreFailure;
  bool busy = true;
  ProjectActivityState selectedProjectActivity = ProjectActivityState.unknown;
  _RestoreWorkflowState _restoreState = _RestoreWorkflowState.idle;
  int _lessonSelectionGeneration = 0;

  List<Lesson> get filteredLessons =>
      lessons.filterLessons(availableLessons, filter);

  bool get canLaunch =>
      !busy &&
      selectedProject != null &&
      toolStatus != null &&
      toolStatus!.isReady;

  bool get canSave => !busy && selectedProject != null;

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
      await _loadChapter();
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

  Future<void> saveProjectAs(String name) async {
    final Project? source = selectedProject;
    if (source == null) {
      return;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    try {
      final Project saved = await projects.saveAs(source, name);
      if (selectedLesson != null) {
        availableProjects = await projects.discoverProjects(selectedLesson!);
      }
      selectedProject = availableProjects.firstWhere(
        (Project project) => project.id == saved.id,
        orElse: () => saved,
      );
      status = 'Saved ${saved.name} as an independent project.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> launchSelectedProject() async {
    final Project? project = selectedProject;
    if (project == null || busy) {
      return;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    try {
      await vsCode.launch(project);
      selectedProjectActivity = ProjectActivityState.active;
      status = 'Opened ${project.name} in a new VS Code window.';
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
