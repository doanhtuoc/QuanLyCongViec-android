import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'models.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const AndroidNotificationDetails _meetingChannel = AndroidNotificationDetails(
    'qlcv_meetings',
    'Nhắc lịch họp & công tác',
    channelDescription: 'Thông báo trước giờ họp và đúng giờ bắt đầu',
    importance: Importance.max,
    priority: Priority.high,
    playSound: true,
    enableVibration: true,
  );

  static const AndroidNotificationDetails _taskChannel = AndroidNotificationDetails(
    'qlcv_tasks',
    'Nhắc hạn công việc',
    channelDescription: 'Thông báo tổng hợp đầu ngày và nhắc trước 1 giờ đến hạn công việc',
    importance: Importance.high,
    priority: Priority.high,
    playSound: true,
    enableVibration: true,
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
      await _plugin.initialize(settings);
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
      await androidImpl?.requestExactAlarmsPermission();
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
  }

  Future<void> showTestNotification() async {
    await init();
    if (!_initialized) return;
    await _plugin.show(
      999999,
      'Quản Lý Công Việc v$kAppVersion',
      'Thông báo nhắc lịch họp & hạn công việc đã hoạt động bình thường!',
      const NotificationDetails(android: _meetingChannel),
    );
  }

  Future<void> rescheduleAll({
    required List<TaskItem> tasks,
    required List<SubtaskItem> subtasks,
    required List<ScheduleItem> schedules,
    required bool enabled,
  }) async {
    await init();
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {
      return;
    }
    if (!enabled) return;

    final now = tz.TZDateTime.now(tz.local);
    final horizon = now.add(const Duration(days: 14));
    int nextId = 1000;

    // 1. Nhắc Lịch công tác & họp (trước giờ họp theo cấu hình + đúng giờ bắt đầu)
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
        );
      }
      if (due.isAfter(now)) {
        await _scheduleSafe(
          id: nextId++,
          when: due,
          title: '⚠️ Đến hạn công việc (${t.gioHan})',
          body: t.tenNhiemVu,
          details: const NotificationDetails(android: _taskChannel),
        );
      }
    }

    // 3. Thông báo tổng hợp đầu giờ sáng (07:30) cho việc & bước nhỏ quá hạn / hôm nay
    int overdue = 0;
    int dueToday = 0;
    for (final t in tasks) {
      if (t.isDeleted || t.trangThai == 'Hoàn thành') continue;
      final d = daysUntilDeadline(t.hanHoanThanh);
      if (d != null && d < 0) overdue++;
      if (d == 0) dueToday++;
    }
    for (final b in subtasks) {
      if (b.isDeleted || b.daXong) continue;
      final d = daysUntilDeadline(b.hanHoanThanh);
      if (d != null && d < 0) overdue++;
      if (d == 0) dueToday++;
    }
    final todayMeetings = schedules.where((s) => !s.isDeleted && s.trangThai == 'Sắp diễn ra' && s.ngay == todayIso()).length;

    if (overdue > 0 || dueToday > 0 || todayMeetings > 0) {
      var morning = tz.TZDateTime(tz.local, now.year, now.month, now.day, 7, 30);
      if (!morning.isAfter(now)) {
        morning = morning.add(const Duration(days: 1));
      }
      final parts = <String>[];
      if (overdue > 0) parts.add('Quá hạn: $overdue');
      if (dueToday > 0) parts.add('Hôm nay: $dueToday');
      if (todayMeetings > 0) parts.add('Lịch họp: $todayMeetings');
      await _scheduleSafe(
        id: 900,
        when: morning,
        title: '📋 Rà soát công việc & lịch hôm nay',
        body: parts.join(' • '),
        details: const NotificationDetails(android: _taskChannel),
      );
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
  }) async {
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        when,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          when,
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        );
      } catch (_) {}
    }
  }
}
