import 'package:flutter/widgets.dart';

import 'app/asmr_app.dart';
import 'app/main_shell.dart';
import 'features/player/audio_playback_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioPlaybackService.initializeProduction();
  try {
    final dependencies = await createProductionDependencies();
    runApp(AsmrApp(dependencies: dependencies));
  } catch (error) {
    runApp(AsmrStartupError(error: error));
  }
}

class AsmrStartupError extends StatelessWidget {
  const AsmrStartupError({super.key, required this.error});
  final Object error;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: Text('无法打开本地作品库，请重新启动应用')),
  );
}
