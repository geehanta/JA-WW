// ---------------------------------------------------------------------------
// login_screen.dart
//
// First screen: logo, username, password, Sign in.
// The gear icon (top right) sets the server address, which is needed for
// the first online sign-in on each phone.
// ---------------------------------------------------------------------------
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../services/services.dart';
import '../theme/app_theme.dart';
// showServerDialog lives in settings_page.dart
import '../widgets/common.dart';
import '../widgets/layout.dart';
import 'settings_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _hidePass = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    // On success AuthService notifies listeners and app.dart swaps to the
    // main shell automatically.
    final err = await auth.login(_user.text, _pass.text);
    if (mounted) {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final tablet = isTablet(context);
    return Scaffold(
      // Topographic pattern behind the whole sign-in screen.
      body: TopoBackground(
        child: SafeArea(
        child: Stack(children: [
          // Form: full height, always vertically centred; wider on tablets.
          CenteredScroll(
            maxWidth: tablet ? 520 : 440,
            padding: EdgeInsets.symmetric(
                horizontal: tablet ? 40 : 26, vertical: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: AppLogo(size: tablet ? 128 : 96)),
                    SizedBox(height: tablet ? 28 : 22),
                    Text('Welcome back',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: tablet ? 32 : 26,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                            color: c.text)),
                    const SizedBox(height: 6),
                    Text('Sign in to start field collection',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: tablet ? 16 : 14, color: c.muted)),
                    SizedBox(height: tablet ? 44 : 34),
                    TextField(
                      controller: _user,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: appInputDecoration(context,
                          label: 'Username', icon: Icons.person_outline),
                    ),
                    SizedBox(height: tablet ? 16 : 12),
                    TextField(
                      controller: _pass,
                      obscureText: _hidePass,
                      onSubmitted: (_) => _signIn(),
                      decoration: appInputDecoration(
                        context,
                        label: 'Password',
                        icon: Icons.lock_outline,
                        suffix: IconButton(
                          icon: Icon(
                              _hidePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: c.muted),
                          onPressed: () =>
                              setState(() => _hidePass = !_hidePass),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.red.withValues(alpha: .08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(
                                color: AppColors.red, fontSize: 13)),
                      ),
                    ],
                    const SizedBox(height: 22),
                    PrimaryButton(
                        label: 'Sign in',
                        inverse: true,
                        busy: _busy,
                        onPressed: _signIn),
                    const SizedBox(height: 18),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                              color: AppColors.green, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Text('Works offline after your first sign-in',
                          style: TextStyle(fontSize: 12.5, color: c.muted)),
                    ]),
                    if (kDebugMode) ...[
                      const SizedBox(height: 8),
                      Text('Debug build: demo / demo signs in without a server',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11.5, color: c.muted)),
                    ],
                    const SizedBox(height: 30),
                    Text('JA-WW Field Collect · v1.0.0',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: c.muted)),
                  ],
                ),
          ),
          // Server settings shortcut (drawn last so it stays tappable).
          Positioned(
            top: 4,
            right: 8,
            child: IconButton(
              tooltip: 'Server settings',
              icon: Icon(Icons.settings_outlined, color: c.muted),
              onPressed: () => showServerDialog(context),
            ),
          ),
        ]),
        ),
      ),
    );
  }
}
