import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'gemini_audio_service.dart';
import 'notification_service.dart';
import 'models.dart';

class SupabaseService extends ChangeNotifier {
  static const _kUrl = 'qlcv_sb_url';
  static const _kAnon = 'qlcv_sb_anon';
  static const _kEmail = 'qlcv_sb_email';
  static const _kAccess = 'qlcv_sb_access';
  static const _kRefresh = 'qlcv_sb_refresh';
  static const _kUserId = 'qlcv_sb_uid';
  static const _kDemo = 'qlcv_demo_mode';
  static const _kDark = 'qlcv_dark_mode';
  static const _kGeminiKey = 'qlcv_gemini_key';
  static const _kGeminiModel = 'qlcv_gemini_model';
  static const _kGeminiModelsCache = 'qlcv_gemini_models_cache';
  static const _kGeminiModelsTs = 'qlcv_gemini_models_ts';
  static const _kSavedRecs = 'qlcv_saved_recordings';
  static const _kNotifEnabled = 'qlcv_notif_enabled';
  static const _kDailyReviewEnabled = 'qlcv_daily_review_enabled';
  static const _kDailyReviewTime = 'qlcv_daily_review_time';

  String url = '';
  String anonKey = '';
  String email = '';
  String accessToken = '';
  String refreshToken = '';
  String userId = '';
  bool isDemo = false;
  bool isDark = false;
  String geminiApiKey = '';
  String geminiModel = kDefaultGeminiModel;
  List<GeminiModelInfo> cachedGeminiModels = List<GeminiModelInfo>.from(kGeminiModelCatalog);
  int geminiModelsUpdatedAtMs = 0;
  bool isLoading = false;
  String? lastSyncTime;
  String? lastError;

  List<TaskItem> tasks = [];
  List<SubtaskItem> subtasks = [];
  List<ResultLogItem> logs = [];
  List<DailyNoteItem> notes = [];
  List<ScheduleItem> schedules = [];
  bool notificationsEnabled = true;
  bool dailyReviewEnabled = true;
  String dailyReviewTime = '07:30';
  List<SavedRecordingItem> savedRecordings = [];

  bool get isAuthenticated => isDemo || (accessToken.isNotEmpty && url.isNotEmpty && anonKey.isNotEmpty);

  Future<void> loadSavedSession() async {
    final prefs = await SharedPreferences.getInstance();
    url = prefs.getString(_kUrl) ?? '';
    anonKey = prefs.getString(_kAnon) ?? '';
    email = prefs.getString(_kEmail) ?? '';
    accessToken = prefs.getString(_kAccess) ?? '';
    refreshToken = prefs.getString(_kRefresh) ?? '';
    userId = prefs.getString(_kUserId) ?? '';
    isDemo = prefs.getBool(_kDemo) ?? false;
    isDark = prefs.getBool(_kDark) ?? false;
    notificationsEnabled = prefs.getBool(_kNotifEnabled) ?? true;
    dailyReviewEnabled = prefs.getBool(_kDailyReviewEnabled) ?? true;
    dailyReviewTime = prefs.getString(_kDailyReviewTime) ?? '07:30';
    geminiApiKey = prefs.getString(_kGeminiKey) ?? '';
    geminiModel = normalizeGeminiModel(prefs.getString(_kGeminiModel));
    geminiModelsUpdatedAtMs = prefs.getInt(_kGeminiModelsTs) ?? 0;
    final rawCache = prefs.getString(_kGeminiModelsCache);
    if (rawCache != null && rawCache.trim().isNotEmpty) {
      try {
        final list = jsonDecode(rawCache);
        if (list is List && list.isNotEmpty) {
          cachedGeminiModels = list
              .whereType<Map>()
              .map((e) => GeminiModelInfo.fromJson(Map<String, dynamic>.from(e)))
              .where((m) => m.id.isNotEmpty && !isDeprecatedGeminiModel(m.id))
              .toList();
        }
      } catch (e) {
        final msg = e.toString();
        if (!msg.contains('404') && !msg.contains('PGRST205') && !msg.contains('does not exist')) {
          lastError = 'Lỗi tải Lịch công tác: $msg';
        }
      }
    }
    if (cachedGeminiModels.isEmpty) {
      cachedGeminiModels = List<GeminiModelInfo>.from(kGeminiModelCatalog);
    }
    final rawRecs = prefs.getString(_kSavedRecs);
    if (rawRecs != null && rawRecs.trim().isNotEmpty) {
      try {
        final list = jsonDecode(rawRecs);
        if (list is List) {
          final loaded = <SavedRecordingItem>[];
          for (final item in list.whereType<Map>()) {
            final rec = SavedRecordingItem.fromJson(Map<String, dynamic>.from(item));
            if (rec.filePath.isNotEmpty && File(rec.filePath).existsSync()) {
              loaded.add(rec);
            }
          }
          savedRecordings = loaded;
        }
      } catch (_) {}
    }
    notifyListeners();
    if (isDemo) {
      _loadDemoData();
    } else if (isAuthenticated) {
      await syncAll();
    }
    if (geminiApiKey.isNotEmpty) {
      // Làm mới danh sách model ngầm định kỳ mỗi 7 ngày (không chặn khởi động)
      refreshGeminiModels(force: false);
    }
  }

  Future<void> toggleDarkMode(bool value) async {
    isDark = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDark, value);
    notifyListeners();
  }

  Future<void> _persistSavedRecordings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedRecs, jsonEncode(savedRecordings.map((r) => r.toJson()).toList()));
  }

  Future<void> addSavedRecording(SavedRecordingItem rec) async {
    savedRecordings.removeWhere((r) => r.id == rec.id || r.filePath == rec.filePath);
    savedRecordings.insert(0, rec);
    notifyListeners();
    await _persistSavedRecordings();
  }

  Future<void> markRecordingProcessed(String id, {String? newTitle}) async {
    final idx = savedRecordings.indexWhere((r) => r.id == id);
    if (idx >= 0) {
      savedRecordings[idx].isProcessed = true;
      if (newTitle != null && newTitle.trim().isNotEmpty) {
        savedRecordings[idx].title = newTitle.trim();
      }
      notifyListeners();
      await _persistSavedRecordings();
    }
  }

  Future<void> deleteSavedRecording(String id) async {
    final idx = savedRecordings.indexWhere((r) => r.id == id);
    if (idx >= 0) {
      final path = savedRecordings[idx].filePath;
      savedRecordings.removeAt(idx);
      notifyListeners();
      await _persistSavedRecordings();
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> saveGeminiSettings({required String apiKey, required String model}) async {
    geminiApiKey = apiKey.trim();
    geminiModel = normalizeGeminiModel(model);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGeminiKey, geminiApiKey);
    await prefs.setString(_kGeminiModel, geminiModel);
    notifyListeners();
  }

  Future<List<GeminiModelInfo>> refreshGeminiModels({bool force = false, String? overrideKey}) async {
    final key = (overrideKey ?? geminiApiKey).trim();
    if (key.isEmpty) return cachedGeminiModels;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const sevenDaysMs = 7 * 24 * 60 * 60 * 1000;
    if (!force && geminiModelsUpdatedAtMs > 0 && (nowMs - geminiModelsUpdatedAtMs) < sevenDaysMs) {
      return cachedGeminiModels;
    }
    try {
      final live = await GeminiAudioService.fetchAvailableModels(key);
      if (live.isNotEmpty) {
        cachedGeminiModels = live;
        geminiModelsUpdatedAtMs = nowMs;
        if (!live.any((m) => m.id == geminiModel)) {
          geminiModel = live.first.id;
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kGeminiModelsCache, jsonEncode(live.map((m) => m.toJson()).toList()));
        await prefs.setInt(_kGeminiModelsTs, nowMs);
        await prefs.setString(_kGeminiModel, geminiModel);
        notifyListeners();
      }
      return cachedGeminiModels;
    } catch (_) {
      if (force) rethrow;
      return cachedGeminiModels;
    }
  }

  Future<void> login({
    required String projectUrl,
    required String key,
    required String userEmail,
    required String password,
  }) async {
    final cleanUrl = projectUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanKey = key.trim();
    final cleanEmail = userEmail.trim();
    if (cleanUrl.isEmpty || cleanKey.isEmpty || cleanEmail.isEmpty || password.isEmpty) {
      throw Exception('Vui lòng nhập đầy đủ Project URL, Anon Key, Email và Mật khẩu.');
    }

    final resp = await http
        .post(
          Uri.parse('$cleanUrl/auth/v1/token?grant_type=password'),
          headers: {
            'apikey': cleanKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'email': cleanEmail, 'password': password}),
        )
        .timeout(const Duration(seconds: 20));

    final body = _tryDecode(resp.body);
    if (resp.statusCode >= 400) {
      final msg = body is Map
          ? (body['error_description'] ?? body['msg'] ?? body['message'] ?? 'Sai thông tin đăng nhập')
          : 'Lỗi đăng nhập (${resp.statusCode})';
      throw Exception(msg.toString());
    }

    url = cleanUrl;
    anonKey = cleanKey;
    email = cleanEmail;
    accessToken = (body['access_token'] ?? '').toString();
    refreshToken = (body['refresh_token'] ?? '').toString();
    userId = (body['user'] is Map ? (body['user']['id'] ?? '') : '').toString();
    isDemo = false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUrl, url);
    await prefs.setString(_kAnon, anonKey);
    await prefs.setString(_kEmail, email);
    await prefs.setString(_kAccess, accessToken);
    await prefs.setString(_kRefresh, refreshToken);
    await prefs.setString(_kUserId, userId);
    await prefs.setBool(_kDemo, false);

    notifyListeners();
    await syncAll();
  }

  Future<void> startDemoMode() async {
    isDemo = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDemo, true);
    _loadDemoData();
    notifyListeners();
  }

  Future<void> logout() async {
    accessToken = '';
    refreshToken = '';
    userId = '';
    isDemo = false;
    tasks = [];
    subtasks = [];
    logs = [];
    notes = [];
    lastSyncTime = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccess);
    await prefs.remove(_kRefresh);
    await prefs.remove(_kUserId);
    await prefs.setBool(_kDemo, false);
    notifyListeners();
  }

  Future<bool> _refreshAccessToken() async {
    if (refreshToken.isEmpty || url.isEmpty || anonKey.isEmpty) return false;
    try {
      final resp = await http
          .post(
            Uri.parse('$url/auth/v1/token?grant_type=refresh_token'),
            headers: {
              'apikey': anonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode >= 400) return false;
      final body = _tryDecode(resp.body);
      if (body is Map && (body['access_token'] ?? '').toString().isNotEmpty) {
        accessToken = body['access_token'].toString();
        if ((body['refresh_token'] ?? '').toString().isNotEmpty) {
          refreshToken = body['refresh_token'].toString();
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kAccess, accessToken);
        await prefs.setString(_kRefresh, refreshToken);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String>? extraHeaders,
    Object? body,
    bool retryOn401 = true,
  }) async {
    final uri = Uri.parse('$url$path');
    final headers = <String, String>{
      'apikey': anonKey,
      'Authorization': 'Bearer $accessToken',
      'Content-Type': 'application/json',
      ...?extraHeaders,
    };

    http.Response resp;
    final encoded = body == null ? null : jsonEncode(body);
    switch (method) {
      case 'GET':
        resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
        break;
      case 'POST':
        resp = await http.post(uri, headers: headers, body: encoded).timeout(const Duration(seconds: 20));
        break;
      case 'PATCH':
        resp = await http.patch(uri, headers: headers, body: encoded).timeout(const Duration(seconds: 20));
        break;
      default:
        throw UnsupportedError(method);
    }

    if (resp.statusCode == 401 && retryOn401) {
      final ok = await _refreshAccessToken();
      if (ok) {
        return _request(method, path, extraHeaders: extraHeaders, body: body, retryOn401: false);
      }
    }
    if (resp.statusCode >= 400) {
      throw Exception('Lỗi Supabase (${resp.statusCode}): ${resp.body}');
    }
    return resp;
  }

  Future<void> syncAll() async {
    if (isDemo) {
      _loadDemoData();
      await rescheduleNotifications();
      notifyListeners();
      return;
    }
    if (!isAuthenticated) return;

    isLoading = true;
    lastError = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        _request('GET', '/rest/v1/nhiem_vu?is_deleted=eq.false&order=thu_tu.asc,han_hoan_thanh.asc&select=*'),
        _request('GET', '/rest/v1/buoc_nho?is_deleted=eq.false&order=thu_tu.asc&select=*'),
        _request('GET', '/rest/v1/nhat_ky_ket_qua?is_deleted=eq.false&order=ngay_cap_nhat.desc,created_at.desc&select=*'),
        _request('GET', '/rest/v1/ghi_chu?is_deleted=eq.false&order=ghim.desc,ngay_ghi.desc,updated_at.desc&select=*'),
      ]);

      final tList = _tryDecode(results[0].body);
      final sList = _tryDecode(results[1].body);
      final lList = _tryDecode(results[2].body);
      final nList = _tryDecode(results[3].body);

      tasks = tList is List ? tList.map((e) => TaskItem.fromJson(e as Map<String, dynamic>)).toList() : [];
      subtasks = sList is List ? sList.map((e) => SubtaskItem.fromJson(e as Map<String, dynamic>)).toList() : [];
      logs = lList is List ? lList.map((e) => ResultLogItem.fromJson(e as Map<String, dynamic>)).toList() : [];
      notes = nList is List ? nList.map((e) => DailyNoteItem.fromJson(e as Map<String, dynamic>)).toList() : [];

      // Đồng bộ bảng lich_cong_tac (bỏ qua êm nếu Supabase chưa chạy SQL v2.5)
      try {
        final scResp = await _request(
          'GET',
          '/rest/v1/lich_cong_tac?is_deleted=eq.false&order=ngay.asc,gio_bat_dau.asc&select=*',
        );
        final scList = _tryDecode(scResp.body);
        schedules = scList is List
            ? scList.map((e) => ScheduleItem.fromJson(e as Map<String, dynamic>)).toList()
            : [];
      } catch (_) {}

      await rescheduleNotifications();

      final now = DateTime.now();
      lastSyncTime =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} • ${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    } catch (e) {
      lastError = e.toString();
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  List<SubtaskItem> subtasksFor(String taskId) =>
      subtasks.where((s) => !s.isDeleted && s.nhiemVuId == taskId).toList()
        ..sort((a, b) => a.thuTu.compareTo(b.thuTu));

  List<ResultLogItem> logsFor(String taskId) =>
      logs.where((l) => !l.isDeleted && l.nhiemVuId == taskId).toList();

  List<String> get allGroups {
    final set = <String>{};
    for (final t in tasks) {
      final g = t.nhomCongViec.trim();
      if (g.isNotEmpty) set.add(g);
    }
    final list = set.toList()..sort();
    return list;
  }

  /// Danh sách rà soát đầu ngày (gồm cả Công việc & Bước nhỏ: quá hạn, hôm nay, 3 ngày tới)
  List<ReviewAlertItem> buildDailyReviewAlerts() {
    final taskMap = {for (final t in tasks) t.id: t};
    final out = <ReviewAlertItem>[];

    for (final t in tasks) {
      if (t.isDeleted || t.trangThai == 'Hoàn thành') continue;
      final diff = daysUntilDeadline(t.hanHoanThanh);
      if (diff == null || diff > 3) continue;
      final bucket = diff < 0 ? 'overdue' : (diff == 0 ? 'today' : 'next_3');
      out.add(ReviewAlertItem(bucket: bucket, isSubtask: false, task: t, daysDiff: diff));
    }

    for (final s in subtasks) {
      if (s.isDeleted || s.daXong || s.trangThai == 'Hoàn thành') continue;
      final parent = taskMap[s.nhiemVuId];
      if (parent == null || parent.isDeleted) continue;
      final diff = daysUntilDeadline(s.hanHoanThanh);
      if (diff == null || diff > 3) continue;
      final bucket = diff < 0 ? 'overdue' : (diff == 0 ? 'today' : 'next_3');
      out.add(ReviewAlertItem(bucket: bucket, isSubtask: true, task: parent, subtask: s, daysDiff: diff));
    }

    out.sort((a, b) {
      final dCmp = a.daysDiff.compareTo(b.daysDiff);
      if (dCmp != 0) return dCmp;
      final pCmp = priorityRank(a.priority).compareTo(priorityRank(b.priority));
      if (pCmp != 0) return pCmp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return out;
  }

  void _pushInBackground(Future<void> Function() action, {String errPrefix = 'Lỗi đồng bộ Cloud'}) {
    if (isDemo) return;
    unawaited(() async {
      try {
        await action();
        if (lastError != null && lastError!.startsWith(errPrefix)) {
          lastError = null;
          notifyListeners();
        }
      } catch (e) {
        lastError = '$errPrefix: $e';
        notifyListeners();
      }
    }());
  }

  void _rescheduleInBackground() {
    unawaited(rescheduleNotifications());
  }

  Future<void> upsertTask(TaskItem task) async {
    final idx = tasks.indexWhere((t) => t.id == task.id);
    if (idx >= 0) {
      tasks[idx] = task;
    } else {
      tasks.insert(0, task);
    }
    notifyListeners();
    _rescheduleInBackground();
    _pushInBackground(
      () => _request(
        'POST',
        '/rest/v1/nhiem_vu?on_conflict=id',
        extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=minimal'},
        body: [task.toSupabaseMap()],
      ),
      errPrefix: 'Chưa đồng bộ được Công việc lên Cloud',
    );
  }

  Future<void> deleteTask(String taskId) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    tasks[idx].isDeleted = true;
    tasks.removeAt(idx);
    notifyListeners();
    _rescheduleInBackground();
    _pushInBackground(
      () => _request(
        'PATCH',
        '/rest/v1/nhiem_vu?id=eq.$taskId',
        extraHeaders: {'Prefer': 'return=minimal'},
        body: {'is_deleted': true, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      ),
      errPrefix: 'Chưa đồng bộ được lệnh xóa Công việc',
    );
  }

  Future<void> upsertSubtask(SubtaskItem sub) async {
    final idx = subtasks.indexWhere((s) => s.id == sub.id);
    if (idx >= 0) {
      subtasks[idx] = sub;
    } else {
      subtasks.add(sub);
    }
    notifyListeners();
    await _recalcParentProgress(sub.nhiemVuId);
    _pushInBackground(
      () => _request(
        'POST',
        '/rest/v1/buoc_nho?on_conflict=id',
        extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=minimal'},
        body: [sub.toSupabaseMap()],
      ),
      errPrefix: 'Chưa đồng bộ được Bước nhỏ lên Cloud',
    );
  }

  Future<void> deleteSubtask(SubtaskItem sub) async {
    subtasks.removeWhere((s) => s.id == sub.id);
    notifyListeners();
    await _recalcParentProgress(sub.nhiemVuId);
    _pushInBackground(
      () => _request(
        'PATCH',
        '/rest/v1/buoc_nho?id=eq.${sub.id}',
        extraHeaders: {'Prefer': 'return=minimal'},
        body: {'is_deleted': true, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      ),
      errPrefix: 'Chưa đồng bộ được lệnh xóa Bước nhỏ',
    );
  }

  Future<void> _recalcParentProgress(String taskId) async {
    final list = subtasksFor(taskId);
    if (list.isEmpty) return;
    final avg = (list.fold<int>(0, (sum, s) => sum + s.phanTramTienDo) / list.length).round().clamp(0, 100);
    final tIdx = tasks.indexWhere((t) => t.id == taskId);
    if (tIdx < 0) return;
    final t = tasks[tIdx];
    t.phanTramTienDo = avg;
    if (avg == 100) {
      t.trangThai = 'Hoàn thành';
    } else if (avg > 0 && (t.trangThai == 'Chưa làm' || t.trangThai == 'Hoàn thành')) {
      t.trangThai = 'Đang làm';
    } else if (avg == 0 && t.trangThai == 'Hoàn thành') {
      t.trangThai = 'Chưa làm';
    }
    await upsertTask(t);
  }

  Future<void> addResultLog(ResultLogItem log) async {
    logs.insert(0, log);
    final tIdx = tasks.indexWhere((t) => t.id == log.nhiemVuId);
    if (tIdx >= 0) {
      final t = tasks[tIdx];
      t.ketQuaMoiNhat = log.noiDungKetQua;
      t.phanTramTienDo = log.tienDoSauCapNhat;
      if (log.sanPham.trim().isNotEmpty) {
        t.sanPhamYeuCau = log.sanPham.trim();
      }
      if (log.tienDoSauCapNhat == 100) {
        t.trangThai = 'Hoàn thành';
      } else if (log.tienDoSauCapNhat > 0 && t.trangThai == 'Chưa làm') {
        t.trangThai = 'Đang làm';
      }
      await upsertTask(t);
    }
    notifyListeners();
    _pushInBackground(
      () => _request(
        'POST',
        '/rest/v1/nhat_ky_ket_qua?on_conflict=id',
        extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=minimal'},
        body: [log.toSupabaseMap()],
      ),
      errPrefix: 'Chưa đồng bộ được Nhật ký kết quả',
    );
  }

  Future<void> upsertNote(DailyNoteItem note) async {
    final idx = notes.indexWhere((n) => n.id == note.id);
    if (idx >= 0) {
      notes[idx] = note;
    } else {
      notes.insert(0, note);
    }
    notes.sort((a, b) {
      if (a.ghim != b.ghim) return a.ghim ? -1 : 1;
      return b.ngayGhi.compareTo(a.ngayGhi);
    });
    notifyListeners();
    _pushInBackground(
      () => _request(
        'POST',
        '/rest/v1/ghi_chu?on_conflict=id',
        extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=minimal'},
        body: [note.toSupabaseMap()],
      ),
      errPrefix: 'Chưa đồng bộ được Ghi chú lên Cloud',
    );
  }

  Future<void> deleteNote(String noteId) async {
    notes.removeWhere((n) => n.id == noteId);
    notifyListeners();
    _pushInBackground(
      () => _request(
        'PATCH',
        '/rest/v1/ghi_chu?id=eq.$noteId',
        extraHeaders: {'Prefer': 'return=minimal'},
        body: {'is_deleted': true, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      ),
      errPrefix: 'Chưa đồng bộ được lệnh xóa Ghi chú',
    );
  }

  dynamic _tryDecode(String raw) {
    if (raw.trim().isEmpty) return {};
    try {
      return jsonDecode(raw);
    } catch (_) {
      return {};
    }
  }

  Future<void> rescheduleNotifications() async {
    await NotificationService.instance.rescheduleAll(
      tasks: tasks,
      subtasks: subtasks,
      schedules: schedules,
      enabled: notificationsEnabled,
      dailyReviewEnabled: dailyReviewEnabled,
      dailyReviewTime: dailyReviewTime,
    );
  }

  Future<void> toggleNotifications(bool enabled) async {
    notificationsEnabled = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNotifEnabled, enabled);
    if (enabled) {
      await NotificationService.instance.ensurePermissions();
    }
    await rescheduleNotifications();
  }

  Future<void> updateDailyReviewSettings({bool? enabled, String? timeHhmm}) async {
    if (enabled != null) dailyReviewEnabled = enabled;
    if (timeHhmm != null && timeHhmm.trim().isNotEmpty) dailyReviewTime = timeHhmm.trim();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDailyReviewEnabled, dailyReviewEnabled);
    await prefs.setString(_kDailyReviewTime, dailyReviewTime);
    if (notificationsEnabled && dailyReviewEnabled) {
      await NotificationService.instance.ensurePermissions();
    }
    await rescheduleNotifications();
  }

  List<ScheduleItem> upcomingSchedules({int days = 3}) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final limit = today.add(Duration(days: days));
    final list = schedules.where((sc) {
      if (sc.isDeleted || sc.trangThai != 'Sắp diễn ra') return false;
      final dt = DateTime.tryParse(sc.ngay);
      if (dt == null) return false;
      final dOnly = DateTime(dt.year, dt.month, dt.day);
      return !dOnly.isBefore(today) && !dOnly.isAfter(limit);
    }).toList();
    list.sort((a, b) {
      final c = a.ngay.compareTo(b.ngay);
      return c != 0 ? c : a.gioBatDau.compareTo(b.gioBatDau);
    });
    return list;
  }

  Future<void> upsertSchedule(ScheduleItem item) async {
    // 1. Cập nhật ngay trên bộ nhớ & giao diện (phản hồi tức thì)
    final idx = schedules.indexWhere((x) => x.id == item.id);
    if (idx >= 0) {
      schedules[idx] = item;
    } else {
      schedules.add(item);
    }
    schedules.sort((a, b) {
      final c = a.ngay.compareTo(b.ngay);
      return c != 0 ? c : a.gioBatDau.compareTo(b.gioBatDau);
    });
    notifyListeners();

    // 2. Đặt lịch thông báo & đồng bộ Supabase chạy ngầm không làm đơ giao diện
    _rescheduleInBackground();
    final payload = item.toSupabaseMap();
    if (userId.isNotEmpty) payload['owner_id'] = userId;
    _pushInBackground(
      () => _request(
        'POST',
        '/rest/v1/lich_cong_tac?on_conflict=id',
        body: [payload],
        extraHeaders: {'Prefer': 'resolution=merge-duplicates,return=minimal'},
      ),
      errPrefix: 'Chưa đồng bộ được Lịch công tác lên Cloud',
    );
  }

  Future<void> deleteSchedule(String scheduleId) async {
    final idx = schedules.indexWhere((x) => x.id == scheduleId);
    if (idx < 0) return;
    schedules[idx].isDeleted = true;
    final removed = schedules.removeAt(idx);
    notifyListeners();

    _rescheduleInBackground();
    _pushInBackground(
      () => _request(
        'PATCH',
        '/rest/v1/lich_cong_tac?id=eq.${removed.id}',
        body: {'is_deleted': true, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      ),
      errPrefix: 'Chưa đồng bộ được lệnh xóa Lịch công tác',
    );
  }

  void _loadDemoData() {
    final now = DateTime.now();
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final dOver = fmt(now.subtract(const Duration(days: 2)));
    final dToday = fmt(now);
    final dNext2 = fmt(now.add(const Duration(days: 2)));
    final dNext7 = fmt(now.add(const Duration(days: 7)));

    tasks = [
      TaskItem(
        id: 'demo-task-1',
        maViec: 'CV-2026-0001',
        tenNhiemVu: 'Tổng hợp báo cáo công tác đấu thầu năm 2026',
        nhomCongViec: 'Công tác Đấu thầu',
        vaiTro: 'Chủ trì',
        mucUuTien: 'Khẩn cấp',
        hanHoanThanh: dOver,
        trangThai: 'Đang làm',
        phanTramTienDo: 60,
        sanPhamYeuCau: 'Báo cáo tổng hợp trình Lãnh đạo Bộ',
        ketQuaMoiNhat: 'Đã tổng hợp xong số liệu 14/16 đơn vị trực thuộc.',
      ),
      TaskItem(
        id: 'demo-task-2',
        maViec: 'CV-2026-0002',
        tenNhiemVu: 'Hoàn thiện dự thảo Quy chế quản lý đấu thầu',
        nhomCongViec: 'Xây dựng Văn bản',
        vaiTro: 'Chủ trì',
        mucUuTien: 'Cao',
        hanHoanThanh: dToday,
        gioHan: '16:30',
        trangThai: 'Đang làm',
        phanTramTienDo: 75,
        sanPhamYeuCau: 'Tờ trình & Dự thảo Quyết định ban hành Quy chế',
      ),
      TaskItem(
        id: 'demo-task-3',
        maViec: 'CV-2026-0003',
        tenNhiemVu: 'Chuẩn bị tài liệu họp giao ban tuần tới',
        nhomCongViec: 'Kế hoạch - Tài chính',
        vaiTro: 'Phối hợp',
        mucUuTien: 'Trung bình',
        hanHoanThanh: dNext7,
        trangThai: 'Chưa làm',
        phanTramTienDo: 25,
      ),
    ];

    subtasks = [
      SubtaskItem(
        id: 'demo-sub-1',
        nhiemVuId: 'demo-task-1',
        tieuDe: 'Đôn đốc 2 đơn vị còn thiếu báo cáo',
        thuTu: 1,
        hanHoanThanh: dToday,
        mucUuTien: 'Khẩn cấp',
        trangThai: 'Đang làm',
        phanTramTienDo: 50,
      ),
      SubtaskItem(
        id: 'demo-sub-2',
        nhiemVuId: 'demo-task-3',
        tieuDe: 'Gửi phiếu tổng hợp tiến độ giải ngân',
        thuTu: 1,
        hanHoanThanh: dNext2,
        mucUuTien: 'Cao',
        trangThai: 'Chưa làm',
        phanTramTienDo: 0,
      ),
    ];

    logs = [
      ResultLogItem(
        id: 'demo-log-1',
        nhiemVuId: 'demo-task-1',
        ngayCapNhat: dToday,
        noiDungKetQua: 'Đã rà soát lại biểu mẫu Thông tư 134 và ghép bảng tổng hợp.',
        tienDoSauCapNhat: 60,
      ),
    ];

    notes = [
      DailyNoteItem(
        id: 'demo-note-1',
        ngayGhi: dToday,
        tieuDe: 'Ghi chú giao ban sáng',
        loai: 'Ghi chú họp',
        noiDung: 'Ưu tiên hoàn thành báo cáo đấu thầu và trình dự thảo Quy chế trước 16h30.',
        ghim: true,
      ),
    ];
    schedules = [
      ScheduleItem(
        id: 'demo-sched-1',
        tieuDe: 'Họp giao ban tuần & rà soát tiến độ các dự án',
        loai: 'Họp',
        ngay: dToday,
        gioBatDau: '09:00',
        gioKetThuc: '10:30',
        diaDiem: 'Phòng họp 302',
        chuTri: 'Lãnh đạo Vụ',
        noiDungChuanBi: 'Báo cáo tổng hợp tiến độ giải ngân & đấu thầu',
        nhacTruocPhut: 15,
      ),
    ];
    lastSyncTime = 'Chế độ Xem thử (Demo)';
  }
}
