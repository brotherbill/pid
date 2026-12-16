import 'package:material_ui/material_ui.dart';

import 'src/core/pid_exception.dart';
import 'src/pid_controller.dart';
import 'src/ui/home_page.dart';

void main() {
  PidController? controller;
  PidException? startupError;
  try {
    controller = PidController.fromEnvironment();
  } on PidException catch (error) {
    startupError = error;
  }

  runApp(PidApp(controller: controller, startupError: startupError));
}

class PidApp extends StatelessWidget {
  const PidApp({
    required this.controller,
    required this.startupError,
    super.key,
  });

  final PidController? controller;
  final PidException? startupError;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'PiD',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: HomePage(controller: controller, startupError: startupError),
    );
  }
}
