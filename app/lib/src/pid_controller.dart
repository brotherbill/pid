import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'core/pid_exception.dart';
import 'custom_lesson_store.dart';
import 'factory_fresh_reset.dart';
import 'lesson_repository.dart';
import 'models.dart';
import 'project_store.dart';
import 'project_sequence_store.dart';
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
    this.factoryFreshResetCoordinator,
    String? executablePath,
  }) : executablePath = executablePath ?? Platform.resolvedExecutable;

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
  final FactoryFreshResetCoordinator? factoryFreshResetCoordinator;
  final String executablePath;

  LessonTab tab = LessonTab.pidLessons;
  String chapter = '01';
  String pidChapter = '01';
  String myLearningChapter = '01';
  String chapterTitle = '';
  Map<int, String> myLearningChapterTitles = <int, String>{};
  String filter = '';
  String projectFilter = '';
  String customFilter = '';
  CustomLessonSort customLessonSort = CustomLessonSort.name;
  CustomLessonSort customProjectSort = CustomLessonSort.name;
  PidTheme pidTheme = PidTheme.sun;
  bool showOriginalEditingReminder = true;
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
  String? activityInspectionFailure;
  ProjectActivityDiagnostic? activityDiagnostic;
  bool activityDiagnosticVisible = false;
  bool busy = true;
  bool settingsBusy = false;
  ProjectActivityState selectedProjectActivity = ProjectActivityState.unknown;
  ProjectActivityState selectedCustomProjectActivity =
      ProjectActivityState.unknown;
  String? selectedCustomProjectInspectionFailure;
  _RestoreWorkflowState _restoreState = _RestoreWorkflowState.idle;
  int _lessonSelectionGeneration = 0;
  int _customLessonSelectionGeneration = 0;
  final Map<String, List<Project>> _projectCache = <String, List<Project>>{};
  bool _customLessonsLoaded = false;
  Future<ToolStatus>? _toolInspection;

  List<Lesson> get filteredLessons =>
      lessons.filterLessons(availableLessons, filter);

  List<Project> get filteredProjects {
    final List<String> terms = projectFilter
        .replaceAll('_', ' ')
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((String word) => word.isNotEmpty)
        .toList();
    if (terms.isEmpty) {
      return List<Project>.of(availableProjects);
    }
    return availableProjects.where((Project project) {
      final String searchable = project.name.replaceAll('_', ' ').toLowerCase();
      return terms.every(searchable.contains);
    }).toList();
  }

  List<CustomLesson> get filteredCustomLessons {
    final List<CustomLesson> chapterLessons = availableCustomLessons
        .where((CustomLesson lesson) => lesson.chapter == myLearningChapter)
        .toList();
    final String normalized = customFilter.trim().toLowerCase();
    if (normalized.isEmpty) {
      return chapterLessons;
    }
    return chapterLessons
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
      !(tab == LessonTab.pidLessons &&
          activeSelectedProject!.isOriginal &&
          selectedProjectActivity == ProjectActivityState.active);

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

  String get authoritativeLessonsPath => lessons.chapterDirectory.path;
  String get developerContentPath => projects.devDirectory.path;
  String get configurationDirectoryPath => settings is FileSettingsRepository
      ? (settings as FileSettingsRepository).file.parent.path
      : 'Unavailable for this settings provider';
  String get settingsFilePath => settings is FileSettingsRepository
      ? (settings as FileSettingsRepository).file.path
      : 'Unavailable for this settings provider';
  bool get canFactoryFreshReset => _factoryFreshResetCoordinator != null;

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
      selectedProjectActivity != ProjectActivityState.active;

  String get restoreUnavailableExplanation {
    final Project? project = selectedProject;
    if (project == null) {
      return 'Select the original lesson project to restore it.';
    }
    if (project.kind != ProjectKind.definitive) {
      return 'Restore Original is available only for the definitive lesson project.';
    }
    if (selectedProjectActivity == ProjectActivityState.active) {
      return 'This project is active. Close it before restoring.';
    }
    if (selectedProjectActivity == ProjectActivityState.unknown) {
      return 'PiD will verify that this project is inactive before restoring.';
    }
    return 'Restoration is unavailable while PiD is busy.';
  }

  String get restoreUnavailableDetails {
    final String? inspectionFailure = activityInspectionFailure;
    if (inspectionFailure == null) {
      return restoreUnavailableExplanation;
    }
    return '$restoreUnavailableExplanation\n'
        'Inspection detail: $inspectionFailure';
  }

  void showActivityDiagnostic() {
    if (selectedProject == null) {
      return;
    }
    activityDiagnosticVisible = true;
    notifyListeners();
  }

  Future<void> initialize() async {
    busy = true;
    error = null;
    pidTheme = PidTheme.sun;
    showOriginalEditingReminder = true;
    notifyListeners();

    try {
      final FactoryFreshResetCoordinator? resetCoordinator =
          _factoryFreshResetCoordinator;
      if (resetCoordinator != null) {
        await resetCoordinator.recoverInterruptedReset();
      }
      final String persistedTab = settings is LearningAreaSettingsRepository
          ? await (settings as LearningAreaSettingsRepository)
                .loadLearningArea()
          : FileSettingsRepository.pidLessonsArea;
      tab = persistedTab == FileSettingsRepository.myLessonsArea
          ? LessonTab.myLessons
          : LessonTab.pidLessons;
      pidChapter = await settings.loadSelectedChapter();
      if (settings
          case final MyLearningChapterSettingsRepository chapterSettings) {
        myLearningChapter = await chapterSettings.loadMyLearningChapter();
      }
      chapter = tab == LessonTab.pidLessons ? pidChapter : myLearningChapter;
      customLessonSort = await settings.loadCustomLessonSort();
      customProjectSort = await settings.loadCustomProjectSort();
      pidTheme = await settings.loadPidTheme();
      showOriginalEditingReminder =
          await settings.loadShowOriginalEditingReminder();
      if (settings case final ChapterTitleSettingsRepository titleSettings) {
        myLearningChapterTitles = await titleSettings
            .loadMyLearningChapterTitles();
      } else {
        myLearningChapterTitles =
            FileSettingsRepository.defaultMyLearningChapterTitles();
      }
      await _loadChapter();
      if (tab == LessonTab.myLessons) {
        _refreshChapterTitle();
      }
      if (tab == LessonTab.myLessons) {
        await _loadCustomLessons();
      }
      status = 'Chapter $chapter loaded.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> changeChapter(String value) async {
    final bool myLearning = tab == LessonTab.myLessons;
    final String? canonical = myLearning
        ? FileSettingsRepository.canonicalizeMyLearningChapter(value)
        : FileSettingsRepository.canonicalizeChapter(value);
    if (canonical == null) {
      error = myLearning
          ? 'Chapter numbers must be whole numbers from 01 through 99.'
          : FileSettingsRepository.validationMessage;
      notifyListeners();
      return false;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    var persisted = false;
    try {
      if (myLearning) {
        if (settings
            case final MyLearningChapterSettingsRepository chapterSettings) {
          await chapterSettings.saveMyLearningChapter(canonical);
          myLearningChapter = canonical;
        } else {
          throw const PidException(
            'My Learning chapter persistence is unavailable.',
          );
        }
      } else {
        await settings.saveSelectedChapter(canonical);
        pidChapter = canonical;
      }
      if (myLearning) {
        await _reloadCustomLessons();
        await _reloadSelectedCustomLesson();
      }
      persisted = true;
      chapter = canonical;
      _projectCache.clear();
      if (!myLearning) {
        await _loadChapter();
      } else {
        _refreshChapterTitle();
      }
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
    return persisted;
  }

  void changeFilter(String value) {
    filter = value;
    notifyListeners();
  }

  void changeProjectFilter(String value) {
    projectFilter = value;
    notifyListeners();
  }

  void changeCustomFilter(String value) {
    customFilter = value;
    notifyListeners();
  }

  Future<void> changeTab(LessonTab value) async {
    if (tab == value) {
      return;
    }
    error = null;
    status = null;
    busy = true;
    notifyListeners();
    try {
      final String persisted = value == LessonTab.pidLessons
          ? FileSettingsRepository.pidLessonsArea
          : FileSettingsRepository.myLessonsArea;
      if (settings case final LearningAreaSettingsRepository learningSettings) {
        await learningSettings.saveLearningArea(persisted);
      }
      tab = value;
      if (value == LessonTab.pidLessons) {
        chapter = pidChapter;
      } else {
        chapter = myLearningChapter;
      }
      _refreshChapterTitle();
      activityDiagnosticVisible = false;
      if (value == LessonTab.myLessons &&
          !_customLessonsLoaded &&
          availableCustomLessons.isEmpty) {
        await _loadCustomLessons();
      }
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> selectLesson(Lesson lesson) async {
    final int generation = ++_lessonSelectionGeneration;
    selectedLesson = lesson;
    _setSelectedProject(null);
    selectedProjectActivity = ProjectActivityState.unknown;
    availableProjects = <Project>[];
    error = null;
    status = null;
    final List<Project>? cached = _projectCache[lesson.id];
    if (cached != null) {
      availableProjects = List<Project>.of(cached);
      busy = false;
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();

    try {
      await projects.ensureDefinitiveSandbox(lesson);
      final List<Project> discovered = await projects.discoverProjects(lesson);
      if (generation != _lessonSelectionGeneration ||
          selectedLesson?.id != lesson.id) {
        return;
      }
      availableProjects = discovered;
      _rememberProjects(lesson.id, availableProjects);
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
    await navigateToProject(project);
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
      final List<Project> discovered = _sortCustomProjects(lesson.projects);
      if (generation != _customLessonSelectionGeneration ||
          selectedCustomLesson?.id != lesson.id) {
        return;
      }
      availableCustomProjects = discovered;
      selectedCustomProject = availableCustomProjects.firstOrNull;
      selectedCustomProjectActivity = ProjectActivityState.unknown;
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
    selectedCustomProject = project;
    selectedCustomProjectActivity = ProjectActivityState.unknown;
    error = null;
    status = null;
    notifyListeners();
  }

  Future<String> nextVariantPrefix() async {
    final Project? source = activeSelectedProject;
    if (source == null) {
      throw const PidException(
        'Select a project before creating a variant.',
        'Choose Original or an existing project as the source.',
      );
    }
    final List<Project> visible = tab == LessonTab.pidLessons
        ? availableProjects
        : availableCustomProjects;
    final int highest = visible.fold<int>(0, (int sequence, Project project) {
      final int candidate = project.allocatedSequence ?? 0;
      return candidate > sequence ? candidate : sequence;
    });
    if (highest >= ProjectSequenceStore.maximumProjects) {
      throw const PidException(
        'This lesson has reached its project limit.',
        'A lesson can contain at most 702 user-defined projects.',
      );
    }
    return ProjectSequenceStore.prefixForSequence(highest + 1);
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
        created = await projects.createVariant(
          source,
          name,
          prepareProject: await _windowsVariantPreparation(),
        );
        final Lesson? lesson = selectedLesson;
        if (lesson != null) {
          availableProjects = await projects.discoverProjects(lesson);
          _rememberProjects(lesson.id, availableProjects);
          _setSelectedProject(
            availableProjects.firstWhere(
              (Project project) => project.id == created.id,
            ),
          );
          selectedProjectActivity = ProjectActivityState.unknown;
        }
      } else {
        created = await customLessons.createVariant(
          source,
          name,
          prepareProject: await _windowsVariantPreparation(),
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
          _rememberProjects(lesson.id, availableProjects);
          _setSelectedProject(
            availableProjects.firstWhere(
              (Project project) => project.id == renamed.id,
            ),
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
          _rememberProjects(lesson.id, availableProjects);
          _setSelectedProject(availableProjects.firstOrNull);
          selectedProjectActivity = ProjectActivityState.unknown;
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
    _setSelectedProject(project);
    selectedProjectActivity = ProjectActivityState.unknown;
    status = null;
    notifyListeners();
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
    if (project.isOriginal) {
      if (selectedProjectActivity == ProjectActivityState.active) {
        error = 'Original project is not available for editing in VS Code.';
        notifyListeners();
        return;
      }
      final Lesson? lesson = selectedLesson;
      if (lesson == null || project.originLessonId != lesson.id) {
        return;
      }
      await restoreOriginalAndOpen();
      return;
    }

    busy = true;
    error = null;
    status = null;
    notifyListeners();

    try {
      final ToolStatus tools = await _ensureTools();
      await vsCode.launch(project, tools: tools);
      selectedProjectActivity = ProjectActivityState.active;
      activityDiagnostic = null;
      activityDiagnosticVisible = false;
      status = 'Opened ${project.name} in a new VS Code window.';
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> optOutOfOriginalEditingReminder() async {
    return setShowOriginalEditingReminder(false);
  }

  Future<bool> setShowOriginalEditingReminder(bool show) async {
    if (settingsBusy) {
      return false;
    }
    settingsBusy = true;
    notifyListeners();
    try {
      await settings.saveShowOriginalEditingReminder(show);
      showOriginalEditingReminder = show;
      error = null;
      return true;
    } catch (caught) {
      _setFailure(caught);
      return false;
    } finally {
      settingsBusy = false;
      notifyListeners();
    }
  }

  Future<bool> changePidTheme(PidTheme theme) async {
    if (settingsBusy) {
      return false;
    }
    settingsBusy = true;
    final PidTheme previousTheme = pidTheme;
    pidTheme = theme;
    notifyListeners();
    try {
      await settings.savePidTheme(theme);
      error = null;
      return true;
    } catch (caught) {
      pidTheme = previousTheme;
      _setFailure(caught);
      return false;
    } finally {
      settingsBusy = false;
      notifyListeners();
    }
  }

  Future<bool> factoryFreshReset() async {
    final FactoryFreshResetCoordinator? resetCoordinator =
        _factoryFreshResetCoordinator;
    if (resetCoordinator == null || busy || settingsBusy) {
      return false;
    }
    busy = true;
    settingsBusy = true;
    error = null;
    status = null;
    notifyListeners();
    try {
      await resetCoordinator.reset();
      chapter = '01';
      pidChapter = '01';
      myLearningChapter = '01';
      chapterTitle = '';
      customLessonSort = CustomLessonSort.name;
      customProjectSort = CustomLessonSort.name;
      pidTheme = PidTheme.sun;
      showOriginalEditingReminder = true;
      tab = LessonTab.pidLessons;
      filter = '';
      projectFilter = '';
      customFilter = '';
      availableCustomLessons = <CustomLesson>[];
      availableCustomProjects = <Project>[];
      selectedCustomLesson = null;
      selectedCustomProject = null;
      _customLessonsLoaded = false;
      _projectCache.clear();
      await _loadChapter();
      status = 'PiD has been restored to Factory Fresh.';
      return true;
    } catch (caught) {
      _setFailure(caught);
      return false;
    } finally {
      settingsBusy = false;
      busy = false;
      notifyListeners();
    }
  }

  FactoryFreshResetCoordinator? get _factoryFreshResetCoordinator {
    final FactoryFreshResetCoordinator? supplied = factoryFreshResetCoordinator;
    if (supplied != null) {
      return supplied;
    }
    if (settings is! FileSettingsRepository) {
      return null;
    }
    return FactoryFreshResetCoordinator(
      projects: projects,
      customLessons: customLessons,
      settings: settings as FileSettingsRepository,
    );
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
      final ToolStatus tools = await _ensureTools();
      await vsCode.launch(project, tools: tools);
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
      final CustomLesson created = await customLessons.createLesson(
        lessonName,
        projectName,
        chapter: myLearningChapter,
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
    busy = true;
    error = null;
    notifyListeners();
    try {
      await settings.saveCustomLessonSort(value);
      customLessonSort = value;
      await _reloadCustomLessons(preferredLessonId: selectedCustomLesson?.id);
    } catch (caught) {
      _setFailure(caught);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> changeCustomProjectSort(CustomLessonSort value) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await settings.saveCustomProjectSort(value);
      customProjectSort = value;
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

  Future<bool> saveMyLearningChapterTitles(Map<int, String> titles) async {
    if (settings is! ChapterTitleSettingsRepository || settingsBusy) {
      return false;
    }
    settingsBusy = true;
    notifyListeners();
    try {
      await (settings as ChapterTitleSettingsRepository)
          .saveMyLearningChapterTitles(titles);
      myLearningChapterTitles = Map<int, String>.of(titles);
      if (tab == LessonTab.myLessons) {
        _refreshChapterTitle();
      }
      error = null;
      return true;
    } catch (caught) {
      _setFailure(caught);
      return false;
    } finally {
      settingsBusy = false;
      notifyListeners();
    }
  }

  Future<void> restoreOriginalAndOpen() async {
    final Project? selected = selectedProject;
    final Lesson? lesson = selectedLesson;
    if (!canRestoreOriginal ||
        selected == null ||
        lesson == null ||
        selected.originLessonId != lesson.id) {
      return;
    }
    await _restoreOriginalAndOpen(selected, lesson);
  }

  Future<void> _restoreOriginalAndOpen(
    Project selected,
    Lesson lesson,
  ) async {
    bool isCurrentSelection() =>
        tab == LessonTab.pidLessons &&
        selectedLesson?.id == lesson.id &&
        selectedProject?.id == selected.id;

    busy = true;
    error = null;
    restoreFailure = null;
    activityDiagnostic = null;
    activityInspectionFailure = null;
    activityDiagnosticVisible = false;
    status = null;
    _restoreState = _RestoreWorkflowState.restoring;
    notifyListeners();

    Project? restored;
    ToolStatus? launchTools;
    try {
      final Project published = await projects.restoreDefinitiveSandbox(
        lesson,
        expectedOriginal: selected,
        prepareStagedProject: (Project stagedProject) async {
          final ToolStatus tools = await _ensureTools();
          launchTools = tools;
          await vsCode.generateConfiguration(stagedProject, tools);
        },
      );
      restored = published;
      if (isCurrentSelection()) {
        availableProjects = availableProjects
            .map(
              (Project project) =>
                  project.id == published.id ? published : project,
            )
            .toList(growable: false);
        _rememberProjects(lesson.id, availableProjects);
        selectedProject = published;
        selectedProjectActivity = ProjectActivityState.inactive;
      }
      _restoreState = _RestoreWorkflowState.opening;
      status = 'Lesson restored successfully.\nOpening in VS Code…';
      notifyListeners();
      await vsCode.launch(published, tools: launchTools);
      if (isCurrentSelection()) {
        selectedProjectActivity = ProjectActivityState.active;
      }
    } catch (caught) {
      if (restored == null) {
        final ProjectActivityState? activity = projects.latestActivityState;
        if (isCurrentSelection()) {
          selectedProjectActivity = activity ?? ProjectActivityState.unknown;
          activityDiagnostic = activity == null
              ? null
              : projects.latestActivityDiagnostic;
          if (activity == null) {
            activityInspectionFailure = _errorDetail(caught);
          }
          activityDiagnosticVisible = false;
        }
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
    toolStatus = await _inspectTools();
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

  void reportOperationFailure(Object caught) {
    _setFailure(caught);
    notifyListeners();
  }

  Future<void> _refreshSelectedProjectActivity() async {
    final Project? project = selectedProject;
    selectedProjectActivity = ProjectActivityState.unknown;
    activityDiagnostic = null;
    activityInspectionFailure = null;
    if (project == null) {
      return;
    }
    try {
      final ProjectActivityState activity = await projects.inspectActivity(
        project,
      );
      if (selectedProject?.id == project.id) {
        selectedProjectActivity = activity;
        activityDiagnostic = projects.latestActivityDiagnostic;
      }
    } catch (caught) {
      if (selectedProject?.id == project.id) {
        selectedProjectActivity = ProjectActivityState.unknown;
        activityDiagnostic = null;
        activityInspectionFailure = _errorDetail(caught);
      }
    }
  }

  Future<void> _loadChapter() async {
    chapterTitle = lessons.readChapterTitle(chapter);
    availableLessons = lessons.discoverLessons(chapter);
    selectedLesson = null;
    _setSelectedProject(null);
    selectedProjectActivity = ProjectActivityState.unknown;
    availableProjects = <Project>[];
    filter = '';
    if (availableLessons.isNotEmpty) {
      await selectLesson(availableLessons.first);
    }
  }

  void _refreshChapterTitle() {
    if (tab == LessonTab.pidLessons) {
      chapterTitle = lessons.readChapterTitle(chapter);
      return;
    }
    final int? number = int.tryParse(chapter);
    if (number != null && number >= 91 && number <= 99) {
      chapterTitle = myLearningChapterTitles[number] ?? '';
      return;
    }
    chapterTitle = lessons.readChapterTitle(chapter);
  }

  Future<void> _loadCustomLessons() async {
    await _reloadCustomLessons();
    await _reloadSelectedCustomLesson();
    _customLessonsLoaded = true;
  }

  Future<void> _reloadCustomLessons({String? preferredLessonId}) async {
    final String? previousId = preferredLessonId ?? selectedCustomLesson?.id;
    availableCustomLessons = await customLessons.discoverLessons(
      sortBy: customLessonSort,
      chapter: myLearningChapter,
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
    _customLessonsLoaded = true;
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
    selectedCustomProjectActivity = ProjectActivityState.unknown;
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

  void _setSelectedProject(Project? project) {
    if (selectedProject?.id != project?.id) {
      activityDiagnostic = null;
      activityInspectionFailure = null;
      activityDiagnosticVisible = false;
    }
    selectedProject = project;
  }

  void _rememberProjects(String lessonId, List<Project> projects) {
    _projectCache[lessonId] = List<Project>.unmodifiable(projects);
  }

  List<Project> _sortCustomProjects(List<Project> projects) {
    final List<Project> sorted = List<Project>.of(projects);
    if (customProjectSort == CustomLessonSort.name) {
      sorted.sort(compareProjectsForDisplay);
    } else {
      DateTime activity(Project project) {
        final DateTime opened = project.lastOpenedAt ?? project.createdAt;
        return opened.isAfter(project.createdAt) ? opened : project.createdAt;
      }

      sorted.sort((Project left, Project right) {
        if (left.isOriginal != right.isOriginal) {
          return left.isOriginal ? -1 : 1;
        }
        final int recent = activity(right).compareTo(activity(left));
        return recent != 0
            ? recent
            : left.name.toLowerCase().compareTo(right.name.toLowerCase());
      });
    }
    return sorted;
  }

  Future<ToolStatus> _ensureTools() async {
    final ToolStatus? cached = toolStatus;
    if (cached != null) {
      return cached;
    }
    final Future<ToolStatus> inspection = _toolInspection ??= _inspectTools();
    try {
      final ToolStatus tools = await inspection;
      toolStatus = tools;
      return tools;
    } finally {
      if (identical(_toolInspection, inspection)) {
        _toolInspection = null;
      }
    }
  }

  Future<ToolStatus> _inspectTools() => vsCode.inspectTools();

  Future<Future<void> Function(Project)?> _windowsVariantPreparation() async {
    if (vsCode.platform != ToolPlatform.windows) {
      return null;
    }
    final ToolStatus tools = await _ensureTools();
    return (Project project) => vsCode.generateConfiguration(project, tools);
  }
}
