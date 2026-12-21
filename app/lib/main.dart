import 'package:material_ui/material_ui.dart';

import 'src/build_identity.dart';
import 'src/core/pid_exception.dart';
import 'src/pid_controller.dart';
import 'src/settings_repository.dart';
import 'src/ui/home_page.dart';

void main() {
  PidController? controller;
  BuildIdentity? buildIdentity;
  PidException? startupError;
  try {
    buildIdentity = BuildIdentity.fromCompileTime();
    controller = PidController.fromEnvironment();
  } on PidException catch (error) {
    startupError = error;
  } on BuildIdentityError catch (error) {
    startupError = PidException(error.toString());
  }

  runApp(
    PidApp(
      controller: controller,
      startupError: startupError,
      buildIdentity: buildIdentity,
    ),
  );
}

class PidApp extends StatelessWidget {
  const PidApp({
    required this.controller,
    required this.startupError,
    required this.buildIdentity,
    super.key,
  });

  final PidController? controller;
  final PidException? startupError;
  final BuildIdentity? buildIdentity;

  @override
  Widget build(BuildContext context) {
    final PidController? activeController = controller;
    if (activeController != null) {
      return ListenableBuilder(
        listenable: activeController,
        builder: (BuildContext context, Widget? child) =>
            _buildApp(activeController.pidTheme),
      );
    }
    return _buildApp(PidTheme.sun);
  }

  Widget _buildApp(PidTheme pidTheme) {
    final bool dark = pidTheme == PidTheme.moon;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'PiD',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
      ),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: HomePage(
        controller: controller,
        startupError: startupError,
        buildIdentity: buildIdentity,
      ),
    );
  }
}
