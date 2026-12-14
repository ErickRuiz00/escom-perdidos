import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../viewmodels/auth_viewmodel.dart';
import '../home/home_shell.dart';
import '../splash_view.dart';
import 'forgot_password_view.dart';
import 'confirm_email_view.dart';
import 'login_view.dart';
import 'register_view.dart';
import 'reset_password_view.dart';

/// La pila de acceso desaparece completa al abrir una sesión.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.authenticated = const HomeShell()});

  final Widget authenticated;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _splashFinished = false;

  void _finishSplash() {
    if (mounted) setState(() => _splashFinished = true);
  }

  @override
  Widget build(BuildContext context) {
    final status = context.select<AuthViewModel, AuthStatus>((vm) => vm.status);
    // La restauración ocurre en paralelo. Solo se abre el acceso cuando ambas
    // tareas terminan; la splash no vuelve a reproducirse al cerrar sesión.
    if (!_splashFinished || status == AuthStatus.unknown) {
      return SplashView(onFinished: _finishSplash);
    }
    // No se retiene la pantalla saliente: evita animar o exponer formularios
    // y datos privados después de cambiar el estado de la sesión.
    return switch (status) {
      AuthStatus.unknown => const SplashView(),
      AuthStatus.unauthenticated => const AuthFlow(),
      AuthStatus.passwordRecovery => const ResetPasswordView(),
      AuthStatus.authenticated => _AuthenticatedFlow(
        child: widget.authenticated,
      ),
    };
  }
}

/// Private routes are removed together with the authenticated session.
class _AuthenticatedFlow extends StatefulWidget {
  const _AuthenticatedFlow({required this.child});
  final Widget child;

  @override
  State<_AuthenticatedFlow> createState() => _AuthenticatedFlowState();
}

class _AuthenticatedFlowState extends State<_AuthenticatedFlow> {
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => NavigatorPopHandler(
    // maybePop respects PopScope: from another tab, back returns to Inicio.
    // pop() would remove the only route and leave a black screen.
    onPopWithResult: (_) => _navigatorKey.currentState!.maybePop(),
    child: Navigator(
      key: _navigatorKey,
      onGenerateRoute: (_) =>
          MaterialPageRoute<void>(builder: (_) => widget.child),
    ),
  );
}

class AuthFlow extends StatefulWidget {
  const AuthFlow({super.key});

  @override
  State<AuthFlow> createState() => _AuthFlowState();
}

class _AuthFlowState extends State<AuthFlow> {
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return NavigatorPopHandler(
      onPopWithResult: (_) => _navigatorKey.currentState!.maybePop(),
      child: Navigator(
        key: _navigatorKey,
        onGenerateRoute: (settings) {
          // El login es la pantalla inicial: sin bienvenida intermedia.
          final page = switch (settings.name) {
            '/register' => const RegisterView(),
            '/forgot-password' => const ForgotPasswordView(),
            '/confirm-email' => ConfirmEmailView(
              email: settings.arguments as String? ?? '',
            ),
            _ => const LoginView(),
          };
          final reduceMotion = MediaQuery.disableAnimationsOf(context);
          return PageRouteBuilder<void>(
            settings: settings,
            transitionDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 320),
            reverseTransitionDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 240),
            pageBuilder: (_, _, _) => page,
            transitionsBuilder: (_, animation, _, child) {
              final curved = animation.drive(
                CurveTween(curve: Curves.easeOutCubic),
              );
              return FadeTransition(
                opacity: curved,
                child: SlideTransition(
                  position: curved.drive(
                    Tween(begin: const Offset(0.04, 0), end: Offset.zero),
                  ),
                  child: child,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
