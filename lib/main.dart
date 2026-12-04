import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'platform/platform.dart';
import 'state/session.dart';
import 'ui/home_screen.dart';
import 'ui/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await platformInit();
  final session = Session();
  await session.load();
  runApp(JellyVideoApp(session: session));
}

class JellyVideoApp extends StatelessWidget {
  final Session session;
  const JellyVideoApp({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    // Même famille de couleurs que JellyMusic, en plus sombre : le thème
    // sombre est toujours utilisé (plus agréable pour la vidéo).
    final theme = ThemeData(
      colorSchemeSeed: const Color(0xFF7C4DFF),
      brightness: Brightness.dark,
    );
    return ChangeNotifierProvider.value(
      value: session,
      child: MaterialApp(
        title: 'JellyVideo',
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: Consumer<Session>(
          builder: (_, s, _) => s.isLoggedIn
              ? const HomeScreen(key: ValueKey('home'))
              : const LoginScreen(key: ValueKey('login')),
        ),
      ),
    );
  }
}
