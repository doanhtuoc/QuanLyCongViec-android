import 'dart:async';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'models.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  final StreamController<String> _tapController = StreamController<String>.broadcast();

  bool _initialized = false;
  bool _rescheduling = false;
  String? _pendingPayload;

  Stream<String> get onNotificationTap => _tapController.stream;

  String? consumePendingPayload() {
    final p = _pendingPayload;
    _pendingPayload = null;
    return p;
  }

  static const AndroidNotificationDetails _meetingChannel = AndroidNotificationDetails(
    'qlcv_meetings_v2',
    'Nhắc lịch họp & công tác',
    channelDescription: 'Thông báo trước giờ họp và đúng giờ bắt đầu',
    importance: Importance.max,
    priority: Priority.max,
    playSound: true,
    enableVibration: true,
    category: AndroidNotificationCategory.alarm,
    visibility: NotificationVisibility.public,
  );

  static const AndroidNotificationDetails _taskChannel = AndroidNotificationDetails(
    'qlcv_tasks_v2',
    'Rà soát & Nhắc hạn công việc',
    channelDescription: 'Thông báo rà soát công việc hằng ngày và nhắc trước 1 giờ đến hạn',
    importance: Importance.high,
    priority: Priority.high,
    playSound: true,
    enableVibration: true,
    visibility: NotificationVisibility.public,
  );

  Future<void> init() async {
    if (_initialized) return;
    try {
      tz_data.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Ho_Chi_Minh'));
    } catch (_) {
      // Giữ múi giờ mặc định nếu không tìm thấy Asia/Ho_Chi_Minh
    }
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);
    try {
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (NotificationResponse resp) {
          final p = (resp.payload ?? '').trim();
          if (p.isNotEmpty) {
            _pendingPayload = p;
            _tapController.add(p);
          }
        },
      );
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
        final p = (launchDetails.notificationResponse?.payload ?? '').trim();
        if (p.isNotEmpty) {
          _pendingPayload = p;
        }
      }
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
  }

  /// Xin quyền thông báo và báo thức chính xác sau khi màn hình chính đã sẵn sàng.
  Future<void> ensurePermissions() async {
    await init();
    if (!_initialized) return;
    try {
      final androidImpl =
          _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
      await androidImpl?.requestExactAlarmsPermission();
    } catch (_) {}
  }

  Future<int> getPendingCount() async {
    await init();
    if (!_initialized) return 0;
    try {
      final list = await _plugin.pendingNotificationRequests();
      return list.length;
    } catch (_) {
      return 0;
    }
  }

  Future<void> showTestNotification({String payload = 'review'}) async {
    await ensurePermissions();
    if (!_initialized) return;
    await _plugin.show(
      999999,
      '📋 Quản Lý Công Việc v$kAppVersion',
      'Thông báo hoạt động tốt! Bấm vào đây để mở Rà soát công việc hôm nay.',
      const NotificationDetails(android: _meetingChannel),
      payload: payload,
    );
  }

  Future<void> rescheduleAll({
    required List<TaskItem> tasks,
    required List<SubtaskItem> subtasks,
    required List<ScheduleItem> schedules,
    required bool enabled,
    bool dailyReviewEnabled = true,
    String dailyReviewTime = '07:30',
  }) async {
    if (_rescheduling) return;
    _rescheduling = true;
    try {
      await init();
      if (!_initialized) return;
      try {
        await _plugin.cancelAll();
      } catch (_) {
        return;
      }
      if (!enabled) return;

      final now = tz.TZDateTime.now(tz.local);
      final horizon = now.add(const Duration(days: 30));
      int nextId = 1000;

      // 1. Nhắc Lịch công tác & họp (trước giờ họp theo thiết lập + đúng giờ bắt đầu)
      for (final sc in schedules) {
        if (sc.isDeleted || sc.trangThai != 'Sắp diễn ra') continue;
        final start = _parseLocalDateTime(sc.ngay, sc.gioBatDau);
        if (start == null || start.isAfter(horizon)) continue;

        final loc = sc.diaDiem.trim().isNotEmpty ? ' • ${sc.diaDiem.trim()}' : '';
        if (sc.nhacTruocPhut > 0) {
          final pre = start.subtract(Duration(minutes: sc.nhacTruocPhut));
          if (pre.isAfter(now)) {
            await _scheduleSafe(
              id: nextId++,
              when: pre,
              title: '⏰ Sắp đến giờ ${sc.loai} (${sc.nhacTruocPhut} phút nữa)',
              body: '${sc.gioBatDau} — ${sc.tieuDe}$loc',
              details: const NotificationDetails(android: _meetingChannel),
              payload: 'schedule',
            );
          }
        }
        if (start.isAfter(now)) {
          await _scheduleSafe(
            id: nextId++,
            when: start,
            title: '🔔 Đến giờ ${sc.loai}: ${sc.gioBatDau}',
            body: '${sc.tieuDe}$loc',
            details: const NotificationDetails(android: _meetingChannel),
            payload: 'schedule',
          );
        }
      }

      // 2. Nhắc Công việc có giờ hạn (trước 1 giờ & đúng giờ hạn)
      for (final t in tasks) {
        if (t.isDeleted || t.trangThai == 'Hoàn thành') continue;
        if (t.hanHoanThanh.trim().isEmpty || t.gioHan.trim().isEmpty) continue;
        final due = _parseLocalDateTime(t.hanHoanThanh, t.gioHan);
        if (due == null || due.isAfter(horizon)) continue;

        final pre1h = due.subtract(const Duration(hours: 1));
        if (pre1h.isAfter(now)) {
          await _scheduleSafe(
            id: nextId++,
            when: pre1h,
            title: '⏳ Công việc sắp đến hạn (còn 1 giờ)',
            body: '${t.tenNhiemVu} — Hạn ${t.gioHan}',
            details: const NotificationDetails(android: _taskChannel),
            payload: 'review',
          );
        }
        if (due.isAfter(now)) {
          await _scheduleSafe(
            id: nextId++,
            when: due,
            title: '⚠️ Đến hạn công việc (${t.gioHan})',
            body: t.tenNhiemVu,
            details: const NotificationDetails(android: _taskChannel),
            payload: 'review',
          );
        }
      }

      // 3. Thông báo Rà soát công việc hằng ngày theo giờ định sẵn (lặp lại mỗi ngày, bấm vào mở Rà soát)
      if (dailyReviewEnabled) {
        int rHour = 7;
        int rMin = 30;
        final tp = dailyReviewTime.trim().split(':');
        if (tp.length >= 2) {
          final h = int.tryParse(tp[0]);
          final m = int.tryParse(tp[1]);
          if (h != null && m != null && h >= 0 && h <= 23 && m >= 0 && m <= 59) {
            rHour = h;
            rMin = m;
          }
        }

        int overdue = 0;
        int dueToday = 0;
        int next3 = 0;
        for (final t in tasks) {
          if (t.isDeleted || t.trangThai == 'Hoàn thành') continue;
          final d = daysUntilDeadline(t.hanHoanThanh);
          if (d == null) continue;
          if (d < 0) {
            overdue++;
          } else if (d == 0) {
            dueToday++;
          } else if (d <= 3) {
            next3++;
          }
        }
        for (final b in subtasks) {
          if (b.isDeleted || b.daXong || b.trangThai == 'Hoàn thành') continue;
          final d = daysUntilDeadline(b.hanHoanThanh);
          if (d == null) continue;
          if (d < 0) {
            overdue++;
          } else if (d == 0) {
            dueToday++;
          } else if (d <= 3) {
            next3++;
          }
        }
        final todayMeetings = schedules
            .where((s) => !s.isDeleted && s.trangThai == 'Sắp diễn ra' && s.ngay == todayIso())
            .length;

        var dailyAt = tz.TZDateTime(tz.local, now.year, now.month, now.day, rHour, rMin);
        if (!dailyAt.isAfter(now)) {
          dailyAt = dailyAt.add(const Duration(days: 1));
        }

        final parts = <String>[];
        if (overdue > 0) parts.add('Quá hạn: $overdue');
        if (dueToday > 0) parts.add('Hôm nay: $dueToday');
        if (next3 > 0) parts.add('3 ngày tới: $next3');
        if (todayMeetings > 0) parts.add('Lịch họp: $todayMeetings');
        final body = parts.isNotEmpty
            ? '${parts.join(' • ')} — Bấm để mở Rà soát công việc'
            : 'Chưa có việc quá hạn • Bấm để xem Rà soát công việc trong ngày';

        await _scheduleSafe(
          id: 900,
          when: dailyAt,
          title: '📋 Rà soát công việc & lịch trong ngày',
          body: body,
          details: const NotificationDetails(android: _taskChannel),
          payload: 'review',
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    } finally {
      _rescheduling = false;
    }
  }

  tz.TZDateTime? _parseLocalDateTime(String isoDate, String hhmm) {
    final ds = isoDate.trim();
    final ts = hhmm.trim();
    if (ds.length < 10 || ts.length < 4) return null;
    final dp = ds.substring(0, 10).split('-');
    final tp = ts.split(':');
    if (dp.length != 3 || tp.length < 2) return null;
    final y = int.tryParse(dp[0]);
    final m = int.tryParse(dp[1]);
    final d = int.tryParse(dp[2]);
    final hh = int.tryParse(tp[0]);
    final mm = int.tryParse(tp[1].substring(0, tp[1].length >= 2 ? 2 : tp[1].length));
    if (y == null || m == null || d == null || hh == null || mm == null) return null;
    try {
      return tz.TZDateTime(tz.local, y, m, d, hh, mm);
    } catch (_) {
      return null;
    }
  }

  Future<void> _scheduleSafe({
    required int id,
    required tz.TZDateTime when,
    required String title,
    required String body,
    required NotificationDetails details,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    for (final mode in const [
      AndroidScheduleMode.alarmClock,
      AndroidScheduleMode.exactAllowWhileIdle,
      AndroidScheduleMode.inexactAllowWhileIdle,
    ]) {
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          when,
          details,
          payload: payload,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: matchDateTimeComponents,
        );
        return;
      } catch (_) {
        // Thử chế độ dự phòng tiếp theo nếu máy giới hạn quyền báo thức chính xác
      }
    }
  }
}
