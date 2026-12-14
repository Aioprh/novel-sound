/// Signed-in Fanqie account state shared by paragraph-comment writes and the
/// online bookshelf.
///
/// The login itself is performed by the platform WebView (Android native
/// plugin / Windows DesktopLogin) through the `fqapp/fanqie_account` channel,
/// which returns the account cookie. The cookie is persisted here so a write
/// or a shelf fetch never has to reopen the login window: the most common case
/// is a single tap inside the reader.
///
/// Only the `sessionid` family is retained; the cookie is stored as a single
/// opaque string in SharedPreferences and never logged or sent to a URL.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'platform_channel.dart';

class FanqieAuthStore {
  FanqieAuthStore._();

  static final FanqieAuthStore instance = FanqieAuthStore._();

  static const _account = AppMethodChannel('fqapp/fanqie_account');
  static const _cookieKey = 'fanqie_auth_cookie';
  static const _nicknameKey = 'fanqie_auth_nickname';
  static const _uidKey = 'fanqie_auth_uid';
  static const _nameKey = 'fanqie_auth_name';
  static const _avatarKey = 'fanqie_auth_avatar';

  String? _cookie;
  String? _nickname;
  String? _uid;
  String? _name;
  String? _avatar;
  bool _loaded = false;
  Future<String?>? _loginFlight;
  Future<void>? _profileFlight;

  /// 登录态变化通知：登录/退出/首次加载后更新，供界面卡片实时刷新。
  final ValueNotifier<bool> loggedIn = ValueNotifier<bool>(false);

  /// 账号资料（uid/昵称/头像）变化通知。
  final ValueNotifier<int> profileRevision = ValueNotifier<int>(0);

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      _cookie = sp.getString(_cookieKey);
      _nickname = sp.getString(_nicknameKey);
      _uid = sp.getString(_uidKey);
      _name = sp.getString(_nameKey);
      _avatar = sp.getString(_avatarKey);
    } catch (_) {
      _cookie = null;
      _nickname = null;
      _uid = null;
      _name = null;
      _avatar = null;
    }
    loggedIn.value = _cookie != null;
  }

  /// Cached cookie without opening any UI. Null when not signed in.
  Future<String?> cachedCookie() async {
    await _ensureLoaded();
    return _cookie;
  }

  /// Whether a cached sessionid is present (cheap, no UI).
  Future<bool> get isLoggedIn async => (await cachedCookie()) != null;

  String? get cookieNow => _cookie;

  String? get nicknameNow => _nickname;

  String? get uidNow => _uid;

  String? get nameNow => _name;

  String? get avatarNow => _avatar;

  /// 拉取并缓存当前账号的 uid/昵称/头像（未知时只需一次请求）。
  Future<void> ensureProfile() async {
    final cookie = await cachedCookie();
    if (cookie == null) return;
    if (_uid != null && _uid!.isNotEmpty) return;
    final inflight = _profileFlight;
    if (inflight != null) return inflight;
    final flow = _doEnsureProfile(cookie);
    _profileFlight = flow;
    try {
      await flow;
    } finally {
      _profileFlight = null;
    }
  }

  Future<void> _doEnsureProfile(String cookie) async {
    try {
      final result = await ApiClient.instance.fanqieProfile(cookie: cookie);
      final uid = '${result['uid'] ?? ''}'.trim();
      final name = '${result['name'] ?? ''}'.trim();
      final avatar = '${result['avatar'] ?? ''}'.trim();
      if (uid.isEmpty && name.isEmpty) return;
      if (uid.isNotEmpty) _uid = uid;
      if (name.isNotEmpty) {
        _name = name;
        _nickname = name;
      }
      if (avatar.isNotEmpty) _avatar = avatar;
      try {
        final sp = await SharedPreferences.getInstance();
        if (uid.isNotEmpty) await sp.setString(_uidKey, uid);
        if (name.isNotEmpty) await sp.setString(_nameKey, name);
        if (avatar.isNotEmpty) await sp.setString(_avatarKey, avatar);
      } catch (_) {}
      profileRevision.value++;
    } catch (_) {
      // 资料加载失败不影响登录态与段评写入。
    }
  }

  /// Opens the official login window (unless a session is already cached) and
  /// persists the returned cookie. Coalesces concurrent callers into one flow.
  ///
  /// Returns the cookie, or null when the user cancelled / login failed.
  Future<String?> login({
    bool? dark,
    bool eink = false,
    bool force = false,
  }) async {
    if (!force) {
      final cached = await cachedCookie();
      if (cached != null) return cached;
    }
    final inflight = _loginFlight;
    if (inflight != null) return inflight;
    final flow = _doLogin(dark: dark, eink: eink);
    _loginFlight = flow;
    try {
      return await flow;
    } finally {
      _loginFlight = null;
    }
  }

  Future<String?> _doLogin({bool? dark, bool eink = false}) async {
    String? cookie;
    try {
      cookie = await _account.invokeMethod<String>('login', {
        'dark': dark,
        'eink': eink,
      });
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') return null;
      return null;
    } on MissingPluginException {
      // Web / test builds have no platform login view.
      return null;
    } catch (_) {
      return null;
    }
    if (cookie == null || cookie.trim().isEmpty) return null;
    if (!_hasSession(cookie)) return null;
    await _persist(cookie.trim());
    await ensureProfile();
    return _cookie;
  }

  static bool _hasSession(String cookie) => cookie.split(';').any((part) {
        final trimmed = part.trim();
        final eq = trimmed.indexOf('=');
        if (eq <= 0 || eq == trimmed.length - 1) return false;
        final key = trimmed.substring(0, eq).trim();
        return const {'sessionid', 'sessionid_ss', 'sid_tt'}.contains(key);
      });

  Future<void> _persist(String cookie) async {
    _cookie = cookie;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_cookieKey, cookie);
    } catch (_) {
      // Session still works in-memory for this run if disk write fails.
    }
    loggedIn.value = true;
  }

  /// Convenience for callers that must have a session: returns the cached
  /// cookie or opens the login window. Null when the user cancels.
  Future<String?> requireCookie({
    bool? dark,
    bool eink = false,
  }) =>
      login(dark: dark, eink: eink);

  /// Signs out: clears the persisted cookie and the platform WebView session.
  Future<void> logout() async {
    _cookie = null;
    _nickname = null;
    _uid = null;
    _name = null;
    _avatar = null;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_cookieKey);
      await sp.remove(_nicknameKey);
      await sp.remove(_uidKey);
      await sp.remove(_nameKey);
      await sp.remove(_avatarKey);
    } catch (_) {}
    try {
      await _account.invokeMethod<void>('clearSession');
    } catch (_) {}
    loggedIn.value = false;
    profileRevision.value++;
  }
}
