import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/dilify_models.dart';

class GoogleAuthService {
  GoogleAuthService._();
  static final GoogleAuthService instance = GoogleAuthService._();

  static const String _serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: 'PEGA_AQUI_TU_WEB_CLIENT_ID.apps.googleusercontent.com',
  );

  static const String _iosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );

  bool _initialized = false;

  Future<GoogleSignIn> _signIn() async {
    final signIn = GoogleSignIn.instance;
    if (!_initialized) {
      await signIn.initialize(
        clientId: (Platform.isIOS && _iosClientId.isNotEmpty)
            ? _iosClientId
            : null,
        serverClientId: _serverClientId.trim().isEmpty
            ? null
            : _serverClientId.trim(),
      );
      _initialized = true;
    }
    return signIn;
  }

  Future<GoogleSignInAccount> _authenticate() async {
    if (_serverClientId.trim().isEmpty ||
        _serverClientId.startsWith('PEGA_AQUI')) {
      throw Exception(
        'Configura tu Web Client ID en _serverClientId dentro de google_auth_service.dart.',
      );
    }
    final signIn = await _signIn();
    try {
      return await signIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw Exception('Inicio de sesión con Google cancelado.');
      }
      rethrow;
    }
  }

  Future<DilifyUserAccount> signInWithGoogle() async {
    final googleUser = await _authenticate();

    if (Firebase.apps.isNotEmpty) {
      try {
        final idToken = googleUser.authentication.idToken;
        if (idToken != null && idToken.isNotEmpty) {
          final credential = GoogleAuthProvider.credential(idToken: idToken);
          final userCred =
              await FirebaseAuth.instance.signInWithCredential(credential);
          final fbUser = userCred.user;
          if (fbUser != null) {
            return DilifyUserAccount(
              uid: fbUser.uid,
              displayName: fbUser.displayName ??
                  googleUser.displayName ??
                  'Usuario Google',
              email: fbUser.email ?? googleUser.email,
              photoUrl: fbUser.photoURL ?? googleUser.photoUrl,
              isGoogleLinked: true,
            );
          }
        }
      } catch (_) {}
    }

    return DilifyUserAccount(
      uid: googleUser.id,
      displayName: googleUser.displayName ?? 'Usuario Google',
      email: googleUser.email,
      photoUrl: googleUser.photoUrl,
      isGoogleLinked: true,
    );
  }

  Future<DilifyUserAccount> signInWithLocalAccount({
    required String fullName,
    required String email,
  }) async {
    return DilifyUserAccount(
      uid: 'local_${email.trim().toLowerCase()}',
      displayName: fullName.trim(),
      email: email.trim(),
      isGoogleLinked: false,
    );
  }

  Future<DilifyUserAccount> linkWithExistingAccount(
    DilifyUserAccount existing,
  ) async {
    final googleUser = await _authenticate();
    if (Firebase.apps.isNotEmpty &&
        FirebaseAuth.instance.currentUser != null) {
      try {
        final idToken = googleUser.authentication.idToken;
        if (idToken != null && idToken.isNotEmpty) {
          final credential = GoogleAuthProvider.credential(idToken: idToken);
          await FirebaseAuth.instance.currentUser!.linkWithCredential(credential);
        }
      } catch (_) {}
    }
    return existing.copyWith(
      uid: Firebase.apps.isNotEmpty &&
              FirebaseAuth.instance.currentUser != null
          ? FirebaseAuth.instance.currentUser!.uid
          : googleUser.id,
      displayName: (googleUser.displayName?.trim().isNotEmpty ?? false)
          ? googleUser.displayName!.trim()
          : existing.displayName,
      email: googleUser.email.isNotEmpty ? googleUser.email : existing.email,
      photoUrl: googleUser.photoUrl ?? existing.photoUrl,
      isGoogleLinked: true,
    );
  }

  Future<void> signOut() async {
    try {
      final signIn = await _signIn();
      await signIn.signOut();
      if (Firebase.apps.isNotEmpty) {
        await FirebaseAuth.instance.signOut();
      }
    } catch (_) {}
  }
}