import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'services/audio_handler.dart';
import 'providers/appearance_provider.dart';
import 'providers/home_widget_provider.dart';
import 'providers/theme_provider.dart';
import 'screens/main_screen.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await initAudioService();

  // Declares the app as spoken audio. `willPauseWhenDucked` matters for a
  // book: a ducked narration is quiet enough to lose the thread but loud
  // enough to distract, so an interruption pauses it instead.
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.speech());

  runApp(
    const ProviderScope(
      child: NarratelyApp(),
    ),
  );
}

class NarratelyApp extends ConsumerWidget {
  const NarratelyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeProvider);
    final appearance = ref.watch(appearanceProvider);
    // Lives for the whole app, so the home screen widget follows playback
    // even while the app is in the background.
    ref.watch(homeWidgetProvider);
    final seed = paletteFor(appearance.palette).seed;

    return MaterialApp(
      title: 'Narrately',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: buildAppTheme(schemeFromSeed(seed, Brightness.light)),
      darkTheme: buildAppTheme(
        schemeFromSeed(
          seed,
          Brightness.dark,
          pureBlack: appearance.pureBlack,
        ),
      ),
      home: const MainScreen(),
    );
  }
}
