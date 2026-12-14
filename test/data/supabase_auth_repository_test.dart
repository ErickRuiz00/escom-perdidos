import 'dart:convert';
import 'dart:async';

import 'package:escom_perdidos/core/errors/app_exception.dart';
import 'package:escom_perdidos/data/local/supabase_auth_storage.dart';
import 'package:escom_perdidos/data/repositories/auth_repository.dart';
import 'package:escom_perdidos/data/services/supabase_service.dart';
import 'package:escom_perdidos/data/services/auth_link_service.dart';
import 'package:escom_perdidos/viewmodels/auth_viewmodel.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

const _id = 'd552bd44-18b0-48be-8077-87c2c087455d';

class _PkceStorage extends sb.GotrueAsyncStorage {
  final values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    values.remove(key);
  }
}

/// Only HTTP is mocked: the real Supabase SDK performs all Auth/REST calls.
/// These tests do not assert that a hosted Supabase project is configured.
class _Backend {
  final requests = <http.Request>[];
  bool rejectLogin = false;
  bool rejectCode = false;
  bool missingProfile = false;
  bool rejectProfile = false;
  bool rejectLink = false;
  bool rejectPkce = false;
  final avatars = <String>{};
  final profile = <String, dynamic>{
    'id': _id,
    'name': 'Ana López',
    'boleta': null,
    'phone': null,
    'notifications_enabled': true,
    'dark_mode': false,
  };

  Map<String, dynamic> get user => {
    'id': _id,
    'aud': 'authenticated',
    'role': 'authenticated',
    'email': 'ana@example.org',
    'app_metadata': {'provider': 'email'},
    'user_metadata': {'name': 'Ana López'},
    'created_at': '2026-11-17T12:00:00Z',
    'email_confirmed_at': '2026-11-17T12:01:00Z',
  };

  Map<String, dynamic> get session {
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'sub': _id,
              'role': 'authenticated',
              'exp':
                  DateTime.now()
                      .add(const Duration(hours: 1))
                      .millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    return {
      'access_token': 'eyJhbGciOiJIUzI1NiJ9.$claims.signature',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': user,
    };
  }

  sb.SupabaseClient client({sb.GotrueAsyncStorage? pkceStorage}) =>
      sb.SupabaseClient(
        'https://test-project.supabase.co',
        'sb_publishable_test',
        authOptions: sb.AuthClientOptions(
          autoRefreshToken: false,
          authFlowType: pkceStorage == null
              ? sb.AuthFlowType.implicit
              : sb.AuthFlowType.pkce,
          pkceAsyncStorage: pkceStorage,
        ),
        httpClient: MockClient((request) async {
          requests.add(request);
          final path = request.url.path;
          // Avatar uploads carry raw image bytes, not JSON.
          final binary =
              request.method == 'POST' &&
              path.startsWith('/storage/v1/object/profile-avatars/');
          final body = binary || request.body.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          Object response;
          var status = 200;
          if (path.endsWith('/signup')) {
            response = {...user, 'email_confirmed_at': null};
          } else if (path.endsWith('/token') &&
              rejectPkce &&
              request.url.queryParameters['grant_type'] == 'pkce') {
            status = 404;
            response = {
              'code': 'flow_state_not_found',
              'msg': 'invalid flow state, no valid flow state found',
            };
          } else if (path.endsWith('/token')) {
            status = rejectLogin ? 400 : 200;
            response = rejectLogin
                ? {
                    'code': 'invalid_credentials',
                    'msg': 'Invalid login credentials',
                  }
                : session;
          } else if (path.endsWith('/verify')) {
            status = rejectCode ? 403 : 200;
            response = rejectCode
                ? {'code': 'otp_expired', 'msg': 'Token expired'}
                : session;
          } else if (path.endsWith('/user')) {
            status = rejectLink && request.method == 'GET' ? 401 : 200;
            response = status == 401
                ? {'code': 'bad_jwt', 'msg': 'Invalid JWT'}
                : user;
          } else if (path.endsWith('/profiles')) {
            if (rejectProfile) {
              status = 403;
              response = {'code': '42501', 'message': 'permission denied'};
            } else if (request.method == 'PATCH') {
              profile.addAll(body);
              response = {'id': _id};
            } else {
              response = missingProfile ? [] : [profile];
            }
          } else if (path.startsWith('/storage/v1/object/sign/')) {
            response = {
              'signedURL':
                  '${path.substring('/storage/v1'.length)}?token=signed',
            };
          } else if (path == '/storage/v1/object/profile-avatars' &&
              request.method == 'DELETE') {
            avatars.removeAll((body['prefixes'] as List).cast<String>());
            response = [];
          } else if (path.startsWith('/storage/v1/object/profile-avatars/') &&
              request.method == 'POST') {
            avatars.add(
              path.substring('/storage/v1/object/profile-avatars/'.length),
            );
            response = {'Key': path.substring('/storage/v1/object/'.length)};
          } else if (path.endsWith('/logout')) {
            status = 204;
            response = {};
          } else if (path.endsWith('/recover') || path.endsWith('/resend')) {
            response = {};
          } else {
            throw StateError('Unexpected endpoint: ${request.method} $path');
          }
          return http.Response(
            status == 204 ? '' : jsonEncode(response),
            status,
            request: request,
            headers: {
              'content-type': 'application/json',
              'x-supabase-api-version': '2024-01-01',
            },
          );
        }),
      );

  Uri link(String type, {String? redirect}) {
    final data = session;
    return Uri.parse(
      '${redirect ?? (type == 'recovery' ? AuthLinkService.recoveryRedirect : AuthLinkService.confirmationRedirect)}#'
      '${Uri(queryParameters: {'access_token': data['access_token'], 'refresh_token': data['refresh_token'], 'token_type': 'bearer', 'expires_in': '3600', 'type': type}).query}',
    );
  }
}

void main() {
  late _Backend backend;
  late sb.SupabaseClient client;
  late AuthRepository repository;

  setUp(() {
    backend = _Backend();
    client = backend.client();
    repository = AuthRepository(
      emailOtpEnabled: true,
      supabase: SupabaseService(
        client: client,
        recoveryClientFactory: backend.client,
      ),
    );
  });

  tearDown(() async {
    await repository.cancelPasswordRecovery();
    await client.dispose();
  });

  test('missing config never accepts local credentials', () async {
    final unavailable = AuthRepository(supabase: SupabaseService());
    final vm = AuthViewModel(unavailable);
    addTearDown(vm.dispose);
    await vm.restoreSession();
    expect(vm.status, AuthStatus.unauthenticated);
    expect(vm.error, contains('--dart-define-from-file'));
    expect(await vm.login('ana@example.org', 'Password2026'), isFalse);
    expect(vm.user, isNull);
    await expectLater(
      unavailable.register(
        name: 'Ana',
        email: 'ana@example.org',
        password: 'Password2026',
      ),
      throwsA(isA<AuthException>()),
    );
    await expectLater(
      unavailable.requestPasswordReset('ana@example.org'),
      throwsA(isA<AuthException>()),
    );
    expect(backend.requests, isEmpty);
  });

  test('configuration accepts only HTTPS and publishable keys', () {
    expect(
      SupabaseService.configurationError(
        'https://test.supabase.co',
        'sb_publishable_publicvalue',
      ),
      isNull,
    );
    for (final key in ['', 'sb_secret_private', 'service_role', 'eyJhbGciOi']) {
      expect(
        SupabaseService.configurationError('https://test.supabase.co', key),
        isNotNull,
      );
    }
    expect(
      SupabaseService.configurationError(
        'http://test.supabase.co',
        'sb_publishable_publicvalue',
      ),
      isNotNull,
    );
  });

  test(
    'signup sends password to Auth and waits for confirmation without caching',
    () async {
      final vm = AuthViewModel(repository);
      addTearDown(vm.dispose);
      expect(
        await vm.register(
          name: 'Ana López',
          email: ' ANA@Example.ORG ',
          password: 'Password2026',
        ),
        isTrue,
      );
      expect(vm.status, AuthStatus.unauthenticated);
      expect(vm.user, isNull);
      expect(client.auth.currentSession, isNull);
      final body = jsonDecode(backend.requests.single.body);
      expect(body['email'], 'ana@example.org');
      expect(body['password'], 'Password2026');
    },
  );

  test(
    'confirmation verifies emailed OTP with Auth and loads private profile',
    () async {
      final user = await repository.confirmEmail('ana@example.org', '123456');
      expect(user.id, _id);
      expect(client.auth.currentSession, isNotNull);
      final body = jsonDecode(backend.requests.first.body);
      expect(body['type'], 'email');
      expect(body['token'], '123456');
      await repository.resendConfirmation('ana@example.org');
      expect(backend.requests.last.url.path, '/auth/v1/resend');
    },
  );

  Future<String> avatarFile(int color) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(ui.Color(color), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(2, 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final dir = await Directory.systemTemp.createTemp('avatar-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/avatar.png';
    await File(path).writeAsBytes(data!.buffer.asUint8List());
    return path;
  }

  test('profile edits never send the avatar path', () async {
    final user = await repository.login('ana@example.org', 'Password2026');
    expect(user.avatarUrl, isNull);
    await repository.updateProfile(
      user.copyWith(name: 'Ana nueva', darkMode: true),
    );
    expect(backend.profile['dark_mode'], isTrue);
    expect(backend.profile.containsKey('avatar_path'), isFalse);
  });

  test(
    'avatar is uploaded to Storage, linked to the profile and replaces the old one',
    () async {
      await repository.login('ana@example.org', 'Password2026');
      final first = await repository.updateAvatar(await avatarFile(0xff0055a5));
      final firstPath = first.avatarObjectPath!;
      expect(firstPath, matches(RegExp('^$_id/[0-9a-f-]{36}[.]png\$')));
      expect(backend.profile['avatar_path'], firstPath);
      expect(backend.avatars, {firstPath});
      expect(first.avatarUrl, contains('profile-avatars/$firstPath'));

      final second = await repository.updateAvatar(
        await avatarFile(0xffaa0033),
      );
      expect(second.avatarObjectPath, isNot(firstPath));
      expect(backend.profile['avatar_path'], second.avatarObjectPath);
      expect(backend.avatars, {second.avatarObjectPath});
    },
  );

  test(
    'login errors and missing/RLS denied profiles never authorize Home',
    () async {
      final vm = AuthViewModel(repository);
      addTearDown(vm.dispose);
      await vm.restoreSession();
      backend.rejectLogin = true;
      expect(await vm.login('ana@example.org', 'bad'), isFalse);
      expect(vm.error, 'Correo o contraseña incorrectos.');
      expect(vm.status, AuthStatus.unauthenticated);
      backend.rejectLogin = false;
      backend.missingProfile = true;
      expect(await vm.login('ana@example.org', 'Password2026'), isFalse);
      expect(vm.error, contains('migración'));
      expect(vm.user, isNull);
      backend.missingProfile = false;
      backend.rejectProfile = true;
      expect(await vm.login('ana@example.org', 'Password2026'), isFalse);
      expect(vm.error, contains('RLS'));
      expect(vm.user, isNull);
    },
  );

  test(
    'restores only SDK session, checks server user and closes session',
    () async {
      await repository.login('ana@example.org', 'Password2026');
      final storedSession = jsonEncode(client.auth.currentSession!.toJson());
      final restarted = backend.client();
      addTearDown(restarted.dispose);
      await restarted.auth.recoverSession(storedSession);
      final restored = AuthRepository(
        supabase: SupabaseService(client: restarted),
      );
      expect((await restored.restoreSession())?.id, _id);
      expect(
        backend.requests.any(
          (r) => r.method == 'GET' && r.url.path == '/auth/v1/user',
        ),
        isTrue,
      );
      await restored.logout();
      expect(restarted.auth.currentSession, isNull);
      expect(await restored.restoreSession(), isNull);
    },
  );

  test(
    'recovery sends email, verifies OTP and updates password without main session',
    () async {
      final vm = AuthViewModel(repository);
      addTearDown(vm.dispose);
      await vm.restoreSession();
      expect(await vm.requestPasswordReset('ana@example.org'), isTrue);
      expect(backend.requests.last.url.path, '/auth/v1/recover');
      expect(
        await vm.resetPassword(
          email: 'ana@example.org',
          code: '123456',
          newPassword: 'NewPassword2026',
        ),
        isTrue,
      );
      expect(vm.status, AuthStatus.unauthenticated);
      expect(client.auth.currentSession, isNull);
      final verify = backend.requests.firstWhere(
        (r) => r.url.path.endsWith('/verify'),
      );
      expect(jsonDecode(verify.body)['type'], 'recovery');
      final update = backend.requests.firstWhere((r) => r.method == 'PUT');
      expect(jsonDecode(update.body)['password'], 'NewPassword2026');
    },
  );

  test(
    'invalid recovery code never changes password or opens a session',
    () async {
      backend.rejectCode = true;
      await expectLater(
        repository.resetPassword(
          email: 'ana@example.org',
          code: '000000',
          newPassword: 'NewPassword2026',
        ),
        throwsA(isA<AuthException>()),
      );
      expect(backend.requests.any((r) => r.method == 'PUT'), isFalse);
      expect(client.auth.currentSession, isNull);
    },
  );

  test(
    'changing password reauthenticates and rejects the wrong current password',
    () async {
      final user = await repository.login('ana@example.org', 'Password2026');
      backend.rejectLogin = true;
      await expectLater(
        repository.changePassword(
          userId: user.id,
          currentPassword: 'wrong',
          newPassword: 'NewPassword2026',
        ),
        throwsA(isA<AuthException>()),
      );
      expect(backend.requests.any((r) => r.method == 'PUT'), isFalse);
      backend.rejectLogin = false;
      final events = <sb.AuthChangeEvent>[];
      final subscription = client.auth.onAuthStateChange.listen(
        (state) => events.add(state.event),
      );
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);
      events.clear();
      await repository.changePassword(
        userId: user.id,
        currentPassword: 'Password2026',
        newPassword: 'NewPassword2026',
      );
      final update = backend.requests.lastWhere((r) => r.method == 'PUT');
      expect(jsonDecode(update.body)['password'], 'NewPassword2026');
      expect(update.url.path, '/auth/v1/user');
      // The check runs on a throwaway client: the app session never signs in
      // again, it only receives the password update.
      await Future<void>.delayed(Duration.zero);
      expect(events, isNot(contains(sb.AuthChangeEvent.signedIn)));
      expect(events, contains(sb.AuthChangeEvent.userUpdated));
    },
  );

  test(
    'standard signup/resend/recovery use callbacks without editable templates',
    () async {
      final standard = AuthRepository(
        supabase: SupabaseService(client: client),
      );
      expect(standard.emailOtpEnabled, isFalse);
      await standard.register(
        name: 'Ana',
        email: 'ana@example.org',
        password: 'Password2026',
      );
      expect(
        backend.requests.last.url.queryParameters['redirect_to'],
        AuthLinkService.confirmationRedirect,
      );
      await standard.resendConfirmation('ana@example.org');
      expect(
        backend.requests.last.url.queryParameters['redirect_to'],
        AuthLinkService.confirmationRedirect,
      );
      await standard.requestPasswordReset('ana@example.org');
      expect(
        backend.requests.last.url.queryParameters['redirect_to'],
        AuthLinkService.recoveryRedirect,
      );
      await expectLater(
        standard.confirmEmail('ana@example.org', '123456'),
        throwsA(isA<AuthException>()),
      );
      await expectLater(
        standard.resetPassword(
          email: 'ana@example.org',
          code: '123456',
          newPassword: 'NewPassword2026',
        ),
        throwsA(isA<AuthException>()),
      );
    },
  );

  test(
    'confirmation link is checked by server and still requires password login',
    () async {
      expect(await repository.openAuthLink(backend.link('signup')), isFalse);
      expect(client.auth.currentSession, isNull);
      expect(
        backend.requests.any(
          (r) => r.method == 'GET' && r.url.path.endsWith('/user'),
        ),
        isTrue,
      );
    },
  );

  test(
    'cold recovery never restores Home and changes password on temporary client',
    () async {
      final links = AuthLinkService()..receive(backend.link('recovery'));
      final vm = AuthViewModel(repository, links: links);
      addTearDown(links.dispose);
      addTearDown(vm.dispose);
      await vm.restoreSession();
      expect(vm.status, AuthStatus.passwordRecovery);
      expect(vm.user, isNull);
      expect(client.auth.currentSession, isNull);
      expect(await vm.finishPasswordRecovery('NewPassword2026'), isTrue);
      expect(vm.status, AuthStatus.unauthenticated);
      expect(vm.notice, contains('Contraseña actualizada'));
      expect(
        jsonDecode(
          backend.requests.lastWhere((r) => r.method == 'PUT').body,
        )['password'],
        'NewPassword2026',
      );
      expect(await vm.finishPasswordRecovery('AnotherPassword2026'), isFalse);
    },
  );

  test(
    'recovery link opened while logged out stays on the new password screen',
    () async {
      final links = AuthLinkService();
      final vm = AuthViewModel(repository, links: links);
      addTearDown(links.dispose);
      addTearDown(vm.dispose);
      await vm.restoreSession();
      expect(vm.status, AuthStatus.unauthenticated);
      final completed = Completer<void>();
      vm.addListener(() {
        if (vm.status == AuthStatus.passwordRecovery &&
            !vm.busy &&
            !completed.isCompleted) {
          completed.complete();
        }
      });
      links.receive(backend.link('recovery'));
      await completed.future.timeout(const Duration(seconds: 5));
      // The SDK announces the sign-out of the old session asynchronously.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(vm.status, AuthStatus.passwordRecovery);
      expect(await vm.finishPasswordRecovery('NewPassword2026'), isTrue);
    },
  );

  test(
    'recovery link during an existing session removes that session and can cancel',
    () async {
      final links = AuthLinkService();
      final vm = AuthViewModel(repository, links: links);
      addTearDown(links.dispose);
      addTearDown(vm.dispose);
      expect(await vm.login('ana@example.org', 'Password2026'), isTrue);
      final completed = Completer<void>();
      vm.addListener(() {
        if (vm.status == AuthStatus.passwordRecovery &&
            !vm.busy &&
            !completed.isCompleted) {
          completed.complete();
        }
      });
      links.receive(backend.link('recovery'));
      await completed.future.timeout(const Duration(seconds: 5));
      expect(vm.user, isNull);
      expect(client.auth.currentSession, isNull);
      expect(await vm.cancelPasswordRecovery(), isTrue);
      expect(await vm.finishPasswordRecovery('NewPassword2026'), isFalse);
      expect(backend.requests.any((r) => r.method == 'PUT'), isFalse);
    },
  );

  test(
    'invalid, expired and wrong-operation links never authorize password updates',
    () async {
      final bad = Uri.parse(
        '${AuthLinkService.recoveryRedirect}#error=access_denied&error_code=otp_expired&error_description=Expired',
      );
      await expectLater(
        repository.openAuthLink(bad),
        throwsA(isA<AuthException>()),
      );
      backend.rejectLink = true;
      await expectLater(
        repository.openAuthLink(backend.link('recovery')),
        throwsA(isA<AuthException>()),
      );
      backend.rejectLink = false;
      await expectLater(
        repository.openAuthLink(
          backend.link('signup', redirect: AuthLinkService.recoveryRedirect),
        ),
        throwsA(isA<AuthException>()),
      );
      await expectLater(
        repository.finishPasswordRecovery('NewPassword2026'),
        throwsA(isA<AuthException>()),
      );
      expect(client.auth.currentSession, isNull);
      expect(backend.requests.any((r) => r.method == 'PUT'), isFalse);
    },
  );

  test(
    'PKCE confirmation and recovery exchange only a code bound to the requesting device',
    () async {
      final storage = _PkceStorage();
      final pkceClient = backend.client(pkceStorage: storage);
      addTearDown(pkceClient.dispose);
      final pkceRepository = AuthRepository(
        supabase: SupabaseService(
          client: pkceClient,
          recoveryClientFactory: () =>
              backend.client(pkceStorage: LinkPkceStorage(storage)),
        ),
      );
      addTearDown(pkceRepository.cancelPasswordRecovery);
      await pkceRepository.register(
        name: 'Ana',
        email: 'ana@example.org',
        password: 'Password2026',
      );
      expect(
        jsonDecode(backend.requests.last.body)['code_challenge_method'],
        's256',
      );
      final originalVerifier = storage.values.values.single.split('/').first;
      expect(
        await pkceRepository.openAuthLink(
          Uri.parse(
            '${AuthLinkService.confirmationRedirect}?code=confirmation-code',
          ),
        ),
        isFalse,
      );
      final exchange = backend.requests.firstWhere(
        (r) => r.url.queryParameters['grant_type'] == 'pkce',
      );
      expect(jsonDecode(exchange.body)['code_verifier'], originalVerifier);
      expect(jsonDecode(exchange.body)['auth_code'], 'confirmation-code');
      expect(storage.values, isEmpty);
      expect(pkceClient.auth.currentSession, isNull);
      await pkceRepository.requestPasswordReset('ana@example.org');
      expect(
        await pkceRepository.openAuthLink(
          Uri.parse('${AuthLinkService.recoveryRedirect}?code=recovery-code'),
        ),
        isTrue,
      );
      expect(pkceClient.auth.currentSession, isNull);
      await pkceRepository.finishPasswordRecovery('NewPassword2026');
      expect(storage.values, isEmpty);
    },
  );

  test(
    'PKCE link without the original device verifier cannot start recovery',
    () async {
      final storage = _PkceStorage();
      final pkceClient = backend.client(pkceStorage: storage);
      addTearDown(pkceClient.dispose);
      final pkceRepository = AuthRepository(
        supabase: SupabaseService(
          client: pkceClient,
          recoveryClientFactory: () =>
              backend.client(pkceStorage: LinkPkceStorage(storage)),
        ),
      );
      await expectLater(
        pkceRepository.openAuthLink(
          Uri.parse('${AuthLinkService.recoveryRedirect}?code=foreign-code'),
        ),
        throwsA(isA<AuthException>()),
      );
      expect(backend.requests, isEmpty);
      await expectLater(
        pkceRepository.finishPasswordRecovery('NewPassword2026'),
        throwsA(isA<AuthException>()),
      );
    },
  );

  test(
    'an old or used recovery link keeps the verifier for the newest link',
    () async {
      final storage = _PkceStorage();
      final pkceClient = backend.client(pkceStorage: storage);
      addTearDown(pkceClient.dispose);
      final pkceRepository = AuthRepository(
        supabase: SupabaseService(
          client: pkceClient,
          recoveryClientFactory: () =>
              backend.client(pkceStorage: LinkPkceStorage(storage)),
        ),
      );
      addTearDown(pkceRepository.cancelPasswordRecovery);
      await pkceRepository.requestPasswordReset('ana@example.org');
      backend.rejectPkce = true;
      await expectLater(
        pkceRepository.openAuthLink(
          Uri.parse('${AuthLinkService.recoveryRedirect}?code=old-code'),
        ),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            contains('más reciente'),
          ),
        ),
      );
      expect(storage.values, isNotEmpty);
      backend.rejectPkce = false;
      expect(
        await pkceRepository.openAuthLink(
          Uri.parse('${AuthLinkService.recoveryRedirect}?code=new-code'),
        ),
        isTrue,
      );
      expect(storage.values, isEmpty);
      await pkceRepository.finishPasswordRecovery('NewPassword2026');
    },
  );

  test('expired email links ask for the newest email', () async {
    await expectLater(
      repository.openAuthLink(
        Uri.parse(
          '${AuthLinkService.recoveryRedirect}?error=access_denied'
          '&error_code=otp_expired&error_description=Email+link+is+invalid',
        ),
      ),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          contains('venció'),
        ),
      ),
    );
  });

  test('server signout removes authenticated state', () async {
    final vm = AuthViewModel(repository);
    addTearDown(vm.dispose);
    expect(await vm.login('ana@example.org', 'Password2026'), isTrue);
    await client.auth.signOut();
    await Future<void>.delayed(Duration.zero);
    expect(vm.status, AuthStatus.unauthenticated);
    expect(vm.user, isNull);
  });
}
