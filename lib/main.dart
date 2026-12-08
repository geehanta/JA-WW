// ---------------------------------------------------------------------------
// main.dart – JA-WW Field Collect
//
// Offline-first field data collection for Wastewater and Feces sampling.
//
// Folder map
//   lib/theme/     colours + Material theme (teal light / orange dark)
//   lib/data/      Drift (SQLite) database: categories + records
//   lib/services/  auth, settings, GPS + weather, sync to the MySQL server
//   lib/forms/     form templates + the multi-step collection modal
//   lib/screens/   login, shell with sidebar, home, lists, sync, settings
//   lib/widgets/   shared UI pieces
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import 'screens/app_shell.dart';
import 'screens/login_screen.dart';
import 'services/services.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initServices(); // database, settings, saved session, sync timer
  runApp(const JaWwApp());
}

class JaWwApp extends StatelessWidget {
  const JaWwApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuild when the theme setting or the signed-in user changes.
    return ListenableBuilder(
      listenable: Listenable.merge([appSettings, auth]),
      builder: (context, _) => MaterialApp(
        title: 'JA-WW Field Collect',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: appSettings.themeMode,
        // Tablets: enlarge all text slightly so screens don't look sparse.
        // (Respects the user's own accessibility font size on top of this.)
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          if (mq.size.shortestSide < 600) return child!;
          final userScale = mq.textScaler.scale(10) / 10;
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(userScale * 1.12)),
            child: child!,
          );
        },
        // Signed in → main shell; otherwise → login.
        home: auth.isSignedIn ? const AppShell() : const LoginScreen(),
      ),
    );
  }
}
