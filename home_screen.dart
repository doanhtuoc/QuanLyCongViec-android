import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../models.dart';
import '../notification_service.dart';
import '../supabase_service.dart';
import '../gemini_audio_service.dart';
import 'schedule_screen.dart';
import 'task_detail_screen.dart';
import 'voice_journal_sheet.dart';

class HomeScreen extends StatefulWidget {
  final SupabaseService service;
  const HomeScreen({super.key, required this.service});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  String _reviewBucket = 'all';
  String _taskChip = 'all';
  bool _hideCompletedTasks = false;
  String _selectedGroup = 'Tất cả';
  // Bộ lọc thời gian cho Công việc (Ngày / Tháng / Quý / Năm)
  String _taskTimeMode = 'all';
  String _taskDayIso = todayIso();
  int _taskYear = DateTime.now().year;
  int _taskMonth = DateTime.now().month;
  int _taskQuarter = ((DateTime.now().month - 1) ~/ 3) + 1;

  // Bộ lọc thời gian & loại cho Nhật ký
  String _noteTypeFilter = 'Tất cả';
  String _noteTimeMode = 'all';
  String _noteDayIso = todayIso();
  int _noteYear = DateTime.now().year;
  int _noteMonth = DateTime.now().month;
  int _noteQuarter = ((DateTime.now().month - 1) ~/ 3) + 1;

  // Trình phát lại âm thanh trực tiếp cho tệp ghi âm đã lưu
  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _playingRecId;
  bool _isPlayingAudio = false;
  Duration _audioPos = Duration.zero;
  Duration _audioDur = Duration.zero;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _playerPosSub;
  StreamSubscription<Duration>? _playerDurSub;
  StreamSubscription<String>? _notifTapSub;

  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _noteSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _playerStateSub = _audioPlayer.onPlayerStateChanged.listen((st) {
      if (!mounted) return;
      setState(() {
        _isPlayingAudio = st == PlayerState.playing;
        if (st == PlayerState.completed || st == PlayerState.stopped) {
          _audioPos = Duration.zero;
        }
      });
    });
    _playerPosSub = _audioPlayer.onPositionChanged.listen((pos) {
      if (mounted) setState(() => _audioPos = pos);
    });
    _playerDurSub = _audioPlayer.onDurationChanged.listen((dur) {
      if (mounted) setState(() => _audioDur = dur);
    });
    _notifTapSub = NotificationService.instance.onNotificationTap.listen(_handleNotificationPayload);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await NotificationService.instance.ensurePermissions();
      if (widget.service.notificationsEnabled) {
        await widget.service.rescheduleNotifications();
      }
      final pending = NotificationService.instance.consumePendingPayload();
      if (pending != null && mounted) {
        _handleNotificationPayload(pending);
      }
    });
  }

  void _handleNotificationPayload(String payload) {
    if (!mounted) return;
    if (payload == 'schedule') {
      _openScheduleScreen();
    } else {
      setState(() {
        _tabIndex = 0;
        _reviewBucket = 'all';
      });
      widget.service.syncAll();
    }
  }

  @override
  void dispose() {
    _playerStateSub?.cancel();
    _playerPosSub?.cancel();
    _playerDurSub?.cancel();
    _notifTapSub?.cancel();
    _audioPlayer.dispose();
    _searchCtrl.dispose();
    _noteSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _togglePlayRecording(SavedRecordingItem rec) async {
    try {
      if (_playingRecId == rec.id && _isPlayingAudio) {
        await _audioPlayer.pause();
        return;
      }
      if (_playingRecId == rec.id && !_isPlayingAudio && _audioPos > Duration.zero) {
        await _audioPlayer.resume();
        return;
      }
      await _audioPlayer.stop();
      setState(() {
        _playingRecId = rec.id;
        _audioPos = Duration.zero;
        _audioDur = Duration(seconds: rec.durationSeconds);
      });
      await _audioPlayer.play(DeviceFileSource(rec.filePath));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không phát được tệp ghi âm: $e')),
        );
      }
    }
  }

  Future<void> _shareRecording(SavedRecordingItem rec) async {
    try {
      await Share.shareXFiles(
        [XFile(rec.filePath)],
        text: 'Tệp ghi âm: ${rec.title}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không chia sẻ được tệp ghi âm: $e')),
        );
      }
    }
  }

  Future<void> _openScheduleScreen({bool openVoice = false, bool openAdd = false}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduleScreen(
          service: widget.service,
          openVoiceOnStart: openVoice,
          openAddOnStart: openAdd,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  String _timeFilterLabel(String mode, String dayIso, int year, int month, int quarter) {
    switch (mode) {
      case 'day':
        return 'Ngày ${formatDateVn(dayIso)}';
      case 'month':
        return 'Tháng $month/$year';
      case 'quarter':
        return 'Quý $quarter/$year';
      case 'year':
        return 'Năm $year';
      default:
        return '';
    }
  }

  Future<void> _openTaskFilterSheet() async {
    String chip = _taskChip;
    String group = _selectedGroup;
    String mode = _taskTimeMode;
    String day = _taskDayIso;
    int year = _taskYear;
    int month = _taskMonth;
    int quarter = _taskQuarter;
    final groups = ['Tất cả', ...widget.service.allGroups];
    if (!groups.contains(group)) group = 'Tất cả';
    final curYear = DateTime.now().year;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Bộ lọc Công việc', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _taskChip = 'all';
                          _selectedGroup = 'Tất cả';
                          _taskTimeMode = 'all';
                        });
                        Navigator.pop(ctx);
                      },
                      child: const Text('Đặt lại'),
                    ),
                  ],
                ),
                const Text('Trạng thái / Tiến độ:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: const [
                    ('all', 'Tất cả'),
                    ('overdue', 'Quá hạn'),
                    ('today', 'Hôm nay'),
                    ('next_3', '3 ngày tới'),
                    ('active', 'Chưa xong'),
                    ('done', 'Hoàn thành'),
                  ]
                      .map((e) => ChoiceChip(
                            label: Text(e.$2, style: const TextStyle(fontSize: 12)),
                            selected: chip == e.$1,
                            onSelected: (_) => setModal(() => chip = e.$1),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: group,
                  decoration: const InputDecoration(labelText: 'Nhóm công việc', border: OutlineInputBorder(), isDense: true),
                  items: groups.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                  onChanged: (v) => setModal(() => group = v ?? 'Tất cả'),
                ),
                const SizedBox(height: 10),
                const Text('Lọc theo thời gian (Ngày / Tháng / Quý / Năm):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: const [
                    ('all', 'Tất cả'),
                    ('day', 'Ngày'),
                    ('month', 'Tháng'),
                    ('quarter', 'Quý'),
                    ('year', 'Năm'),
                  ]
                      .map((e) => ChoiceChip(
                            label: Text(e.$2, style: const TextStyle(fontSize: 12)),
                            selected: mode == e.$1,
                            onSelected: (_) => setModal(() => mode = e.$1),
                          ))
                      .toList(),
                ),
                if (mode == 'day') ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('Chọn ngày: ${formatDateVn(day)}'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.tryParse(day) ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        setModal(() {
                          day =
                              '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                        });
                      }
                    },
                  ),
                ] else if (mode == 'month') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: month,
                          decoration: const InputDecoration(labelText: 'Tháng', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text('Tháng ${i + 1}'))),
                          onChanged: (v) => setModal(() => month = v ?? month),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: year,
                          decoration: const InputDecoration(labelText: 'Năm', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(6, (i) => curYear - 2 + i)
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) => setModal(() => year = v ?? year),
                        ),
                      ),
                    ],
                  ),
                ] else if (mode == 'quarter') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: quarter,
                          decoration: const InputDecoration(labelText: 'Quý', border: OutlineInputBorder(), isDense: true),
                          items: const [1, 2, 3, 4]
                              .map((q) => DropdownMenuItem(value: q, child: Text('Quý $q (Q$q)')))
                              .toList(),
                          onChanged: (v) => setModal(() => quarter = v ?? quarter),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: year,
                          decoration: const InputDecoration(labelText: 'Năm', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(6, (i) => curYear - 2 + i)
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) => setModal(() => year = v ?? year),
                        ),
                      ),
                    ],
                  ),
                ] else if (mode == 'year') ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: year,
                    decoration: const InputDecoration(labelText: 'Chọn năm', border: OutlineInputBorder(), isDense: true),
                    items: List.generate(6, (i) => curYear - 2 + i)
                        .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                        .toList(),
                    onChanged: (v) => setModal(() => year = v ?? year),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _taskChip = chip;
                      _selectedGroup = group;
                      _taskTimeMode = mode;
                      _taskDayIso = day;
                      _taskYear = year;
                      _taskMonth = month;
                      _taskQuarter = quarter;
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('Áp dụng bộ lọc'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openNoteFilterSheet() async {
    String nType = _noteTypeFilter;
    String mode = _noteTimeMode;
    String day = _noteDayIso;
    int year = _noteYear;
    int month = _noteMonth;
    int quarter = _noteQuarter;
    final curYear = DateTime.now().year;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Bộ lọc Sổ Nhật ký', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _noteTypeFilter = 'Tất cả';
                          _noteTimeMode = 'all';
                        });
                        Navigator.pop(ctx);
                      },
                      child: const Text('Đặt lại'),
                    ),
                  ],
                ),
                const Text('Loại ghi chú:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: ['Tất cả', ...kNoteTypes]
                      .map((t) => ChoiceChip(
                            label: Text(t, style: const TextStyle(fontSize: 12)),
                            selected: nType == t,
                            onSelected: (_) => setModal(() => nType = t),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 10),
                const Text('Lọc theo thời gian (Ngày / Tháng / Quý / Năm):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: const [
                    ('all', 'Tất cả'),
                    ('day', 'Ngày'),
                    ('month', 'Tháng'),
                    ('quarter', 'Quý'),
                    ('year', 'Năm'),
                  ]
                      .map((e) => ChoiceChip(
                            label: Text(e.$2, style: const TextStyle(fontSize: 12)),
                            selected: mode == e.$1,
                            onSelected: (_) => setModal(() => mode = e.$1),
                          ))
                      .toList(),
                ),
                if (mode == 'day') ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('Chọn ngày: ${formatDateVn(day)}'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.tryParse(day) ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        setModal(() {
                          day =
                              '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                        });
                      }
                    },
                  ),
                ] else if (mode == 'month') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: month,
                          decoration: const InputDecoration(labelText: 'Tháng', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text('Tháng ${i + 1}'))),
                          onChanged: (v) => setModal(() => month = v ?? month),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: year,
                          decoration: const InputDecoration(labelText: 'Năm', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(6, (i) => curYear - 2 + i)
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) => setModal(() => year = v ?? year),
                        ),
                      ),
                    ],
                  ),
                ] else if (mode == 'quarter') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: quarter,
                          decoration: const InputDecoration(labelText: 'Quý', border: OutlineInputBorder(), isDense: true),
                          items: const [1, 2, 3, 4]
                              .map((q) => DropdownMenuItem(value: q, child: Text('Quý $q (Q$q)')))
                              .toList(),
                          onChanged: (v) => setModal(() => quarter = v ?? quarter),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          value: year,
                          decoration: const InputDecoration(labelText: 'Năm', border: OutlineInputBorder(), isDense: true),
                          items: List.generate(6, (i) => curYear - 2 + i)
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) => setModal(() => year = v ?? year),
                        ),
                      ),
                    ],
                  ),
                ] else if (mode == 'year') ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: year,
                    decoration: const InputDecoration(labelText: 'Chọn năm', border: OutlineInputBorder(), isDense: true),
                    items: List.generate(6, (i) => curYear - 2 + i)
                        .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                        .toList(),
                    onChanged: (v) => setModal(() => year = v ?? year),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _noteTypeFilter = nType;
                      _noteTimeMode = mode;
                      _noteDayIso = day;
                      _noteYear = year;
                      _noteMonth = month;
                      _noteQuarter = quarter;
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('Áp dụng bộ lọc'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openUnifiedAddSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Thêm mới',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: const Color(0xFFEFF6FF),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF1D4ED8),
                  child: Icon(Icons.checklist_rounded, color: Colors.white),
                ),
                title: const Text('Thêm Công việc', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Tạo nhiệm vụ, nhóm việc, hạn hoàn thành & bước nhỏ', style: TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openTask(null);
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: const Color(0xFFF5F3FF),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF7C3AED),
                  child: Icon(Icons.calendar_month_rounded, color: Colors.white),
                ),
                title: const Text('Thêm Lịch công tác / Họp', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Tạo lịch họp, địa điểm, chủ trì & nhắc lịch tự động', style: TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openScheduleScreen(openAdd: true);
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: const Color(0xFFF0FDF4),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF15803D),
                  child: Icon(Icons.note_add_rounded, color: Colors.white),
                ),
                title: const Text('Thêm Ghi chú / Nhật ký', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Ghi chép nhật ký ngày, biên bản họp hoặc ý tưởng', style: TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openNoteEditor();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openTask(TaskItem? task, {String? initialSubtaskId}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TaskDetailScreen(
          service: widget.service,
          existingTask: task,
          initialSubtaskId: initialSubtaskId,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openVoiceJournal({SavedRecordingItem? initialRecording}) async {
    final msg = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => VoiceJournalSheet(
        service: widget.service,
        initialRecording: initialRecording,
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (msg != null && msg.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  String _fmtRecDuration(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _fmtRecSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _fmtRecDate(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final l = dt.toLocal();
    return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${l.year} '
        '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _confirmDeleteRecording(SavedRecordingItem rec) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa tệp ghi âm?'),
        content: Text(
          'Xóa vĩnh viễn tệp ghi âm "${rec.title}" khỏi bộ nhớ máy? Hành động này không thể hoàn tác.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa tệp'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.service.deleteSavedRecording(rec.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã xóa tệp ghi âm khỏi máy.')),
        );
      }
    }
  }

  Future<void> _openGeminiSettingsDialog() async {
    final keyCtrl = TextEditingController(text: widget.service.geminiApiKey);
    String selectedModel = normalizeGeminiModel(widget.service.geminiModel);
    List<GeminiModelInfo> models = List<GeminiModelInfo>.from(widget.service.cachedGeminiModels);
    if (!models.any((m) => m.id == selectedModel)) {
      models.insert(
        0,
        GeminiModelInfo(
          id: selectedModel,
          tier: 'Tùy chỉnh',
          badge: 'Đang dùng',
          note: 'Mô hình hiện đang được chọn.',
          isFreeFriendly: true,
        ),
      );
    }
    bool obscure = true;
    bool fetching = false;
    bool autoStarted = false;
    String? fetchNote;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          if (!autoStarted && keyCtrl.text.trim().isNotEmpty) {
            autoStarted = true;
            Future.microtask(() async {
              if (!ctx.mounted) return;
              setDlg(() {
                fetching = true;
                fetchNote = 'Đang tự động cập nhật danh sách model từ Google...';
              });
              try {
                final live = await widget.service.refreshGeminiModels(force: true, overrideKey: keyCtrl.text.trim());
                if (!ctx.mounted) return;
                setDlg(() {
                  models = List<GeminiModelInfo>.from(live);
                  if (!models.any((m) => m.id == selectedModel) && models.isNotEmpty) {
                    selectedModel = models.first.id;
                  }
                  fetchNote = 'Đã tự động cập nhật ${models.length} model đang hoạt động từ Google.';
                });
              } catch (_) {
                if (!ctx.mounted) return;
                setDlg(() => fetchNote = null);
              } finally {
                if (ctx.mounted) setDlg(() => fetching = false);
              }
            });
          }
          return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 14,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.90,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.auto_awesome, color: Color(0xFF2563EB)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Cấu hình Gemini AI',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Text(
                  'Chọn mô hình Gemini đang hoạt động để chuyển ghi âm trong Nhật ký thành Biên bản hoặc Tóm tắt.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'Gemini API Key',
                    hintText: 'AIza...',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setDlg(() => obscure = !obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: fetching
                            ? null
                            : () async {
                                final k = keyCtrl.text.trim();
                                if (k.isEmpty) {
                                  setDlg(() => fetchNote = 'Vui lòng dán Gemini API Key trước khi tải danh sách.');
                                  return;
                                }
                                setDlg(() {
                                  fetching = true;
                                  fetchNote = 'Đang tải danh sách model từ Google...';
                                });
                                try {
                                  final live = await widget.service.refreshGeminiModels(force: true, overrideKey: k);
                                  if (!ctx.mounted) return;
                                  setDlg(() {
                                    models = live;
                                    if (!models.any((m) => m.id == selectedModel) && models.isNotEmpty) {
                                      selectedModel = models.first.id;
                                    }
                                    fetchNote = 'Đã tải ${models.length} model đang hoạt động từ API Key.';
                                  });
                                } catch (e) {
                                  if (!ctx.mounted) return;
                                  setDlg(() => fetchNote = e.toString().replaceFirst('Exception: ', ''));
                                } finally {
                                  if (ctx.mounted) setDlg(() => fetching = false);
                                }
                              },
                        icon: fetching
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.cloud_download_outlined, size: 18),
                        label: const Text('Tải danh sách model từ API Key'),
                      ),
                    ),
                  ],
                ),
                if (fetchNote != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    fetchNote!,
                    style: TextStyle(
                      fontSize: 11,
                      color: fetchNote!.startsWith('Đã tải') ? const Color(0xFF15803D) : const Color(0xFFB91C1C),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Chọn mô hình (bấm vào dòng để chọn):',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: models.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final m = models[idx];
                      final isSel = m.id == selectedModel;
                      final tierColor = m.isFreeFriendly ? const Color(0xFF15803D) : const Color(0xFFB45309);
                      final badgeBg = m.badge.contains('★')
                          ? const Color(0xFFDBEAFE)
                          : (m.isFreeFriendly ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7));
                      final badgeFg = m.badge.contains('★')
                          ? const Color(0xFF1D4ED8)
                          : (m.isFreeFriendly ? const Color(0xFF15803D) : const Color(0xFFB45309));
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setDlg(() => selectedModel = m.id),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isSel ? const Color(0xFFEFF6FF) : Theme.of(ctx).cardColor,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                              width: isSel ? 2 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isSel ? Icons.radio_button_checked : Icons.radio_button_off,
                                    size: 18,
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      m.id,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: badgeBg,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      m.badge,
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeFg),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                m.tier,
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: tierColor),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                m.note,
                                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    await widget.service.saveGeminiSettings(
                      apiKey: keyCtrl.text.trim(),
                      model: selectedModel,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Đã lưu cấu hình Gemini AI ($selectedModel).')),
                      );
                    }
                  },
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Lưu cấu hình AI'),
                ),
              ],
            ),
          ),
        );
        },
      ),
    );
    keyCtrl.dispose();
  }

  Future<void> _openNoteEditor([DailyNoteItem? existing]) async {
    final titleCtrl = TextEditingController(text: existing?.tieuDe ?? '');
    final bodyCtrl = TextEditingController(text: existing?.noiDung ?? '');
    String loai = kNoteTypes.contains(existing?.loai) ? existing!.loai : 'Nhật ký ngày';
    String ngay = existing?.ngayGhi ?? todayIso();
    bool ghim = existing?.ghim ?? false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        existing == null ? 'Thêm ghi chú / nhật ký' : 'Sửa ghi chú',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: Icon(ghim ? Icons.push_pin : Icons.push_pin_outlined, color: const Color(0xFFD97706)),
                      onPressed: () => setModal(() => ghim = !ghim),
                    ),
                    if (existing != null)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                        onPressed: () async {
                          await widget.service.deleteNote(existing.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tiêu đề ghi chú *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: loai,
                        decoration: const InputDecoration(labelText: 'Loại', border: OutlineInputBorder()),
                        items: kNoteTypes.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) => setModal(() => loai = v ?? 'Nhật ký ngày'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.event, size: 18),
                      label: Text(formatDateVn(ngay)),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: DateTime.tryParse(ngay) ?? DateTime.now(),
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) {
                          setModal(() {
                            ngay =
                                '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                          });
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: bodyCtrl,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung chi tiết',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () async {
                    final t = titleCtrl.text.trim();
                    if (t.isEmpty) return;
                    final note = DailyNoteItem(
                      id: existing?.id ?? generateUuidV4(),
                      ngayGhi: ngay,
                      tieuDe: t,
                      loai: loai,
                      noiDung: bodyCtrl.text.trim(),
                      nhiemVuId: existing?.nhiemVuId,
                      ghim: ghim,
                    );
                    await widget.service.upsertNote(note);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('Lưu ghi chú'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final titles = ['Rà soát hôm nay', 'Danh sách Công việc', 'Sổ Ghi chú & Nhật ký', 'Cài đặt & Đồng bộ'];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex]),
        actions: [
          IconButton(
            icon: Container(
              padding: const EdgeInsets.all(5),
              decoration: const BoxDecoration(
                color: Color(0xFFDC2626),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.mic, color: Colors.white, size: 18),
            ),
            tooltip: 'Ghi âm chung (AI → Việc / Lịch / Nhật ký)',
            onPressed: () => _openVoiceJournal(),
          ),
          IconButton(
            icon: const Icon(Icons.calendar_month_outlined),
            tooltip: 'Lịch công tác & họp',
            onPressed: () => _openScheduleScreen(),
          ),
          if (s.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                ),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.sync),
              tooltip: 'Đồng bộ Supabase',
              onPressed: () => s.syncAll(),
            ),
        ],
      ),
      body: Column(
        children: [
          if (s.isDemo)
            Container(
              width: double.infinity,
              color: const Color(0xFFFEF3C7),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: const Text(
                'Đang ở chế độ Xem thử (Demo) — Vào tab Cài đặt để đăng xuất và kết nối Supabase.',
                style: TextStyle(fontSize: 12, color: Color(0xFF92400E)),
              ),
            ),
          if (s.lastError != null)
            Container(
              width: double.infinity,
              color: const Color(0xFFFEE2E2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                s.lastError!,
                style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                _buildReviewTab(),
                _buildTasksTab(),
                _buildNotesTab(),
                _buildSettingsTab(),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: _tabIndex < 3
          ? FloatingActionButton.extended(
              onPressed: _openUnifiedAddSheet,
              icon: const Icon(Icons.add),
              label: const Text('Thêm mới'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.notifications_active_outlined), selectedIcon: Icon(Icons.notifications_active), label: 'Rà soát'),
          NavigationDestination(icon: Icon(Icons.checklist_outlined), selectedIcon: Icon(Icons.checklist), label: 'Công việc'),
          NavigationDestination(icon: Icon(Icons.book_outlined), selectedIcon: Icon(Icons.book), label: 'Nhật ký'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Cài đặt'),
        ],
      ),
    );
  }

  Widget _buildReviewTab() {
    final alerts = widget.service.buildDailyReviewAlerts();
    final over = alerts.where((a) => a.bucket == 'overdue').toList();
    final tod = alerts.where((a) => a.bucket == 'today').toList();
    final nxt = alerts.where((a) => a.bucket == 'next_3').toList();

    final shown = _reviewBucket == 'all'
        ? alerts
        : alerts.where((a) => a.bucket == _reviewBucket).toList();

    Color bannerBg;
    String headline;
    if (over.isNotEmpty) {
      bannerBg = const Color(0xFFB91C1C);
      headline = 'CẢNH BÁO: CÓ ${over.length} MỤC QUÁ HẠN CẦN XỬ LÝ NGAY!';
    } else if (tod.isNotEmpty) {
      bannerBg = const Color(0xFFB45309);
      headline = 'CHÚ Ý: CÓ ${tod.length} MỤC ĐẾN HẠN TRONG HÔM NAY';
    } else if (nxt.isNotEmpty) {
      bannerBg = const Color(0xFF1D4ED8);
      headline = 'NHẮC VIỆC: ${nxt.length} MỤC ĐẾN HẠN TRONG 3 NGÀY TỚI';
    } else {
      bannerBg = const Color(0xFF15803D);
      headline = 'TUYỆT VỜI! KHÔNG CÓ VIỆC QUÁ HẠN HAY GẤP';
    }

    return RefreshIndicator(
      onRefresh: () => widget.service.syncAll(),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: bannerBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ngày ${formatDateVn(todayIso())}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  headline,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Chạm trực tiếp vào từng mục để mở ngay chi tiết công việc hoặc bước nhỏ.',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (_) {
              final upSched = widget.service.upcomingSchedules(days: 3);
              return Card(
                margin: EdgeInsets.zero,
                color: const Color(0xFFF0F9FF),
                child: Padding(
                  padding: const EdgeInsets.all(11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.calendar_month, size: 18, color: Color(0xFF0369A1)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Lịch công tác & họp (${upSched.length} mục tới)',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0C4A6E)),
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                            onPressed: () => _openScheduleScreen(openVoice: true),
                            icon: const Icon(Icons.mic, size: 15, color: Color(0xFFDC2626)),
                            label: const Text('Nói lịch', style: TextStyle(fontSize: 12)),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                            onPressed: () => _openScheduleScreen(),
                            child: const Text('Xem tất cả', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      if (upSched.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Text(
                            'Chưa có lịch họp trong 3 ngày tới. Bấm "Nói lịch" hoặc "Xem tất cả" để thêm.',
                            style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                          ),
                        )
                      else
                        ...upSched.take(3).map((sc) => InkWell(
                              onTap: () => _openScheduleScreen(),
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: sc.ngay == todayIso() ? const Color(0xFFFEE2E2) : const Color(0xFFE0F2FE),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${sc.ngay == todayIso() ? 'Hôm nay' : formatDateVn(sc.ngay).substring(0, 5)} ${sc.gioBatDau}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: sc.ngay == todayIso() ? const Color(0xFFB91C1C) : const Color(0xFF0369A1),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${sc.tieuDe}${sc.diaDiem.isNotEmpty ? ' • ${sc.diaDiem}' : ''}',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _kpiCard('QUÁ HẠN', over.length, const Color(0xFFDC2626), 'overdue'),
              const SizedBox(width: 8),
              _kpiCard('HÔM NAY', tod.length, const Color(0xFFD97706), 'today'),
              const SizedBox(width: 8),
              _kpiCard('3 NGÀY TỚI', nxt.length, const Color(0xFF0284C7), 'next_3'),
            ],
          ),
          const SizedBox(height: 10),
          if (_reviewBucket != 'all')
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _reviewBucket = 'all'),
                icon: const Icon(Icons.filter_alt_off, size: 16),
                label: Text('Đang lọc • Bấm để xem tất cả (${alerts.length})'),
              ),
            ),
          if (shown.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'Không có công việc hay bước nhỏ nào trong mục này.',
                    style: TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            )
          else
            ...shown.map((a) {
              final accent = a.bucket == 'overdue'
                  ? const Color(0xFFDC2626)
                  : (a.bucket == 'today' ? const Color(0xFFD97706) : const Color(0xFF0284C7));
              final tag = a.bucket == 'overdue'
                  ? 'QUÁ HẠN ${a.daysDiff.abs()} NGÀY'
                  : (a.bucket == 'today' ? 'HÔM NAY' : 'CÒN ${a.daysDiff} NGÀY');
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _openTask(a.task, initialSubtaskId: a.isSubtask ? a.subtask?.id : null),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: accent, width: 5)),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(tag, style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                            if (a.isSubtask) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEEF2FF),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Bước nhỏ',
                                  style: TextStyle(color: Color(0xFF4338CA), fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                            const Spacer(),
                            Text(
                              'Hạn: ${formatDateVn(a.deadline)}',
                              style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(a.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text(
                          '${a.isSubtask ? 'Thuộc: ${a.task.tenNhiemVu} • ' : ''}${a.task.nhomCongViec.isNotEmpty ? '${a.task.nhomCongViec} • ' : ''}Tiến độ: ${a.progress}%',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _kpiCard(String label, int count, Color color, String key) {
    final active = _reviewBucket == key;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _reviewBucket = active ? 'all' : key),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: active ? color.withValues(alpha: 0.14) : Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: active ? color : const Color(0xFFE2E8F0), width: active ? 2 : 1),
          ),
          child: Column(
            children: [
              Text(
                '$count',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color),
              ),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTasksTab() {
    final s = widget.service;
    final kw = removeDiacritics(_searchCtrl.text.trim());
    final groups = ['Tất cả', ...s.allGroups];
    if (!groups.contains(_selectedGroup)) _selectedGroup = 'Tất cả';

    bool subMatchesTime(SubtaskItem b) {
      if (_taskTimeMode == 'all') return true;
      return matchesTimeFilter(
        b.hanHoanThanh,
        mode: _taskTimeMode,
        dayIso: _taskDayIso,
        year: _taskYear,
        month: _taskMonth,
        quarter: _taskQuarter,
      );
    }

    bool subMatchesChip(SubtaskItem b) {
      if (_taskChip == 'all') return true;
      if (_taskChip == 'overdue') {
        final bd = daysUntilDeadline(b.hanHoanThanh);
        return !b.daXong && bd != null && bd < 0;
      }
      if (_taskChip == 'today') {
        return !b.daXong && daysUntilDeadline(b.hanHoanThanh) == 0;
      }
      if (_taskChip == 'next_3') {
        final bd = daysUntilDeadline(b.hanHoanThanh);
        return !b.daXong && bd != null && bd > 0 && bd <= 3;
      }
      if (_taskChip == 'done') return b.daXong;
      if (_taskChip == 'active') return !b.daXong;
      return true;
    }

    bool subMatchesKeyword(SubtaskItem b) {
      if (kw.isEmpty) return true;
      return removeDiacritics('${b.tieuDe} ${b.ghiChu}').contains(kw);
    }

    bool subMatchesAll(SubtaskItem b) => subMatchesTime(b) && subMatchesChip(b) && subMatchesKeyword(b);

    final hasActiveTaskFilter = _taskChip != 'all' || _taskTimeMode != 'all' || kw.isNotEmpty;

    final doneTaskCount = s.tasks.where((t) => !t.isDeleted && t.trangThai == 'Hoàn thành').length;
    final filtered = s.tasks.where((t) {
      if (t.isDeleted) return false;
      if (_hideCompletedTasks && _taskChip != 'done' && t.trangThai == 'Hoàn thành') return false;
      if (_selectedGroup != 'Tất cả' && t.nhomCongViec != _selectedGroup) return false;
      final subs = s.subtasksFor(t.id);

      // 1. Kiểm tra điều kiện thời gian (khớp công việc chính HOẶC bất kỳ bước nhỏ nào)
      final refDate = t.hanHoanThanh.trim().isNotEmpty ? t.hanHoanThanh : t.ngayBatDau;
      final taskTimeOk = _taskTimeMode == 'all' ||
          matchesTimeFilter(
            refDate,
            mode: _taskTimeMode,
            dayIso: _taskDayIso,
            year: _taskYear,
            month: _taskMonth,
            quarter: _taskQuarter,
          );
      final anySubTimeOk = _taskTimeMode == 'all' || subs.any(subMatchesTime);
      if (!taskTimeOk && !anySubTimeOk) return false;

      // 2. Kiểm tra điều kiện trạng thái / hạn (khớp công việc chính HOẶC bước nhỏ)
      bool taskChipOk = true;
      if (_taskChip == 'overdue') {
        final td = daysUntilDeadline(t.hanHoanThanh);
        taskChipOk = t.trangThai != 'Hoàn thành' && td != null && td < 0;
      } else if (_taskChip == 'today') {
        taskChipOk = t.trangThai != 'Hoàn thành' && daysUntilDeadline(t.hanHoanThanh) == 0;
      } else if (_taskChip == 'next_3') {
        final td = daysUntilDeadline(t.hanHoanThanh);
        taskChipOk = t.trangThai != 'Hoàn thành' && td != null && td > 0 && td <= 3;
      } else if (_taskChip == 'done') {
        taskChipOk = t.trangThai == 'Hoàn thành';
      } else if (_taskChip == 'active') {
        taskChipOk = t.trangThai != 'Hoàn thành';
      }
      final anySubChipAndTimeOk = subs.any((b) => subMatchesTime(b) && subMatchesChip(b));
      if (!(taskTimeOk && taskChipOk) && !anySubChipAndTimeOk) return false;

      // 3. Kiểm tra từ khóa tìm kiếm (khớp công việc chính HOẶC bước nhỏ)
      if (kw.isNotEmpty) {
        final hay = removeDiacritics(
          '${t.tenNhiemVu} ${t.nhomCongViec} ${t.maViec} ${t.sanPhamYeuCau} ${t.donViGiao} ${subs.map((b) => '${b.tieuDe} ${b.ghiChu}').join(' ')}',
        );
        if (!hay.contains(kw)) return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Tìm công việc, bước nhỏ, nhóm...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Builder(
                builder: (_) {
                  final activeCount = (_taskChip != 'all' ? 1 : 0) +
                      (_selectedGroup != 'Tất cả' ? 1 : 0) +
                      (_taskTimeMode != 'all' ? 1 : 0);
                  return OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      side: BorderSide(
                        color: activeCount > 0 ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                      ),
                    ),
                    onPressed: _openTaskFilterSheet,
                    icon: Icon(
                      Icons.tune,
                      size: 18,
                      color: activeCount > 0 ? const Color(0xFF2563EB) : null,
                    ),
                    label: Text(activeCount > 0 ? 'Lọc ($activeCount)' : 'Lọc'),
                  );
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Row(
            children: [
              FilterChip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  _hideCompletedTasks ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  size: 15,
                ),
                label: Text(
                  _hideCompletedTasks && doneTaskCount > 0
                      ? 'Đang ẩn việc đã xong ($doneTaskCount)'
                      : 'Ẩn việc đã xong',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _hideCompletedTasks,
                onSelected: (v) => setState(() {
                  _hideCompletedTasks = v;
                  if (v && _taskChip == 'done') _taskChip = 'all';
                }),
              ),
              const Spacer(),
              Text(
                '${filtered.length} công việc',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        if (_taskChip != 'all' || _selectedGroup != 'Tất cả' || _taskTimeMode != 'all')
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (_taskChip != 'all')
                        InputChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            const {
                              'overdue': 'Quá hạn',
                              'today': 'Hôm nay',
                              'next_3': '3 ngày tới',
                              'active': 'Chưa xong',
                              'done': 'Hoàn thành',
                            }[_taskChip] ?? _taskChip,
                            style: const TextStyle(fontSize: 11),
                          ),
                          onDeleted: () => setState(() => _taskChip = 'all'),
                        ),
                      if (_selectedGroup != 'Tất cả')
                        InputChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(_selectedGroup, style: const TextStyle(fontSize: 11)),
                          onDeleted: () => setState(() => _selectedGroup = 'Tất cả'),
                        ),
                      if (_taskTimeMode != 'all')
                        InputChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            _timeFilterLabel(_taskTimeMode, _taskDayIso, _taskYear, _taskMonth, _taskQuarter),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onDeleted: () => setState(() => _taskTimeMode = 'all'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => s.syncAll(),
            child: filtered.isEmpty
                ? ListView(
                    children: const [
                      SizedBox(height: 80),
                      Center(child: Text('Không tìm thấy công việc phù hợp.')),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 80),
                    itemCount: filtered.length,
                    itemBuilder: (_, idx) {
                      final t = filtered[idx];
                      final subs = s.subtasksFor(t.id);
                      final doneSubs = subs.where((b) => b.daXong).length;
                      final diff = daysUntilDeadline(t.hanHoanThanh);
                      final isOver = t.trangThai != 'Hoàn thành' && diff != null && diff < 0;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _openTask(t),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (t.nhomCongViec.isNotEmpty)
                                      Expanded(
                                        child: Text(
                                          t.nhomCongViec,
                                          style: const TextStyle(fontSize: 11, color: Color(0xFF1E3A8A), fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      )
                                    else
                                      const Spacer(),
                                    if (t.hanHoanThanh.isNotEmpty)
                                      Text(
                                        formatDateVn(t.hanHoanThanh),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: isOver ? const Color(0xFFDC2626) : const Color(0xFF475569),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  t.tenNhiemVu,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    decoration: t.trangThai == 'Hoàn thành' ? TextDecoration.lineThrough : null,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: LinearProgressIndicator(
                                          value: t.phanTramTienDo / 100.0,
                                          minHeight: 7,
                                          color: t.trangThai == 'Hoàn thành'
                                              ? const Color(0xFF16A34A)
                                              : (isOver ? const Color(0xFFDC2626) : const Color(0xFF2563EB)),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text('${t.phanTramTienDo}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${t.trangThai} • ${t.vaiTro} • ${t.mucUuTien}${subs.isNotEmpty ? ' • Bước nhỏ: $doneSubs/${subs.length}' : ''}',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                                if (hasActiveTaskFilter && subs.any(subMatchesAll)) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Bước nhỏ khớp bộ lọc:',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF1E3A8A)),
                                        ),
                                        const SizedBox(height: 4),
                                        for (final b in subs.where(subMatchesAll).take(5))
                                          InkWell(
                                            onTap: () => _openTask(t, initialSubtaskId: b.id),
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 2),
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    b.daXong ? Icons.check_circle : Icons.radio_button_unchecked,
                                                    size: 14,
                                                    color: b.daXong ? const Color(0xFF16A34A) : const Color(0xFF2563EB),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      b.tieuDe,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        decoration: b.daXong ? TextDecoration.lineThrough : null,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  if (b.hanHoanThanh.trim().isNotEmpty) ...[
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      formatDateVn(b.hanHoanThanh),
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.w600,
                                                        color: (!b.daXong && (daysUntilDeadline(b.hanHoanThanh) ?? 0) < 0)
                                                            ? const Color(0xFFDC2626)
                                                            : const Color(0xFF475569),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildNotesTab() {
    final s = widget.service;
    final kw = removeDiacritics(_noteSearchCtrl.text.trim());
    final filtered = s.notes.where((n) {
      if (_noteTypeFilter != 'Tất cả' && n.loai != _noteTypeFilter) return false;
      if (_noteTimeMode != 'all' &&
          !matchesTimeFilter(
            n.ngayGhi,
            mode: _noteTimeMode,
            dayIso: _noteDayIso,
            year: _noteYear,
            month: _noteMonth,
            quarter: _noteQuarter,
          )) {
        return false;
      }
      if (kw.isEmpty) return true;
      return removeDiacritics('${n.tieuDe} ${n.noiDung} ${n.loai}').contains(kw);
    }).toList();
    final noteFilterCount = (_noteTypeFilter != 'Tất cả' ? 1 : 0) + (_noteTimeMode != 'all' ? 1 : 0);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _noteSearchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Tìm trong sổ ghi chú & nhật ký...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  side: BorderSide(
                    color: noteFilterCount > 0 ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                  ),
                ),
                onPressed: _openNoteFilterSheet,
                icon: Icon(
                  Icons.tune,
                  size: 18,
                  color: noteFilterCount > 0 ? const Color(0xFF2563EB) : null,
                ),
                label: Text(noteFilterCount > 0 ? 'Lọc ($noteFilterCount)' : 'Lọc'),
              ),
            ],
          ),
        ),
        if (noteFilterCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                children: [
                  if (_noteTypeFilter != 'Tất cả')
                    InputChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(_noteTypeFilter, style: const TextStyle(fontSize: 11)),
                      onDeleted: () => setState(() => _noteTypeFilter = 'Tất cả'),
                    ),
                  if (_noteTimeMode != 'all')
                    InputChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        _timeFilterLabel(_noteTimeMode, _noteDayIso, _noteYear, _noteMonth, _noteQuarter),
                        style: const TextStyle(fontSize: 11),
                      ),
                      onDeleted: () => setState(() => _noteTimeMode = 'all'),
                    ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Card(
            color: const Color(0xFFEFF6FF),
            margin: EdgeInsets.zero,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openVoiceJournal(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDC2626),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.mic, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ghi âm -> Biên bản / Tóm tắt AI',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E3A8A)),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Tự lưu tệp trên máy phòng mất mạng; bấm phân tích & trích việc bất cứ lúc nào',
                            style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Color(0xFF1E3A8A)),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => s.syncAll(),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
              children: [
                if (s.savedRecordings.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.audio_file_outlined, size: 18, color: Color(0xFFB45309)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Ghi âm đã lưu trên máy (${s.savedRecordings.length} tệp)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ),
                            if (s.savedRecordings.any((r) => !r.isProcessed))
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${s.savedRecordings.where((r) => !r.isProcessed).length} chờ xử lý',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Chạm vào từng tệp để mở lại và bấm Phân tích AI khi có mạng.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF78350F)),
                        ),
                        const SizedBox(height: 8),
                        ...s.savedRecordings.map((rec) {
                          final statusBg = rec.isProcessed
                              ? const Color(0xFFDCFCE7)
                              : const Color(0xFFFFEDD5);
                          final statusFg = rec.isProcessed
                              ? const Color(0xFF15803D)
                              : const Color(0xFFC2410C);
                          final statusLabel = rec.isProcessed ? 'Đã lập biên bản' : 'Chưa phân tích';
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _openVoiceJournal(initialRecording: rec),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Row(
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        (_playingRecId == rec.id && _isPlayingAudio)
                                            ? Icons.pause_circle_filled
                                            : Icons.play_circle_fill,
                                        color: const Color(0xFF2563EB),
                                        size: 28,
                                      ),
                                      tooltip: 'Nghe lại tệp ghi âm',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                      onPressed: () => _togglePlayRecording(rec),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  rec.title,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13,
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: statusBg,
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  statusLabel,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                    color: statusFg,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${_fmtRecDate(rec.createdAt)} • ${_fmtRecDuration(rec.durationSeconds)} • ${_fmtRecSize(rec.fileSizeBytes)}',
                                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                          ),
                                          if (_playingRecId == rec.id && _audioDur.inSeconds > 0) ...[
                                            const SizedBox(height: 4),
                                            LinearProgressIndicator(
                                              value: (_audioPos.inMilliseconds / _audioDur.inMilliseconds).clamp(0.0, 1.0),
                                              minHeight: 4,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.share_outlined, size: 19, color: Color(0xFF0369A1)),
                                      tooltip: 'Chia sẻ / Xuất tệp .m4a',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _shareRecording(rec),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 19, color: Color(0xFFDC2626)),
                                      tooltip: 'Xóa tệp ghi âm',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _confirmDeleteRecording(rec),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
                if (filtered.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 60),
                    child: Center(child: Text('Chưa có ghi chú nào.')),
                  )
                else
                  ...filtered.map((n) {
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                          n.ghim ? Icons.push_pin : Icons.description_outlined,
                          color: n.ghim ? const Color(0xFFD97706) : const Color(0xFF2563EB),
                        ),
                        title: Text(n.tieuDe, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          '${formatDateVn(n.ngayGhi)} • ${n.loai}${n.noiDung.isNotEmpty ? '\n${n.noiDung}' : ''}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _openNoteEditor(n),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTab() {
    final s = widget.service;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.account_circle_outlined, size: 36, color: Color(0xFF1E3A8A)),
                title: Text(s.isDemo ? 'Chế độ Xem thử (Demo)' : (s.email.isEmpty ? 'Tài khoản Supabase' : s.email)),
                subtitle: Text(s.isDemo ? 'Dữ liệu mẫu cục bộ' : s.url),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.sync),
                title: const Text('Đồng bộ dữ liệu ngay'),
                subtitle: Text('Lần cuối: ${s.lastSyncTime ?? 'Chưa đồng bộ'}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => s.syncAll(),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.auto_awesome, color: Color(0xFF2563EB)),
                title: const Text('Gemini AI (Ghi âm & Biên bản)'),
                subtitle: Text(
                  s.geminiApiKey.isNotEmpty
                      ? 'Đã cấu hình API Key • Model: ${s.geminiModel}'
                      : 'Chưa cấu hình API Key • Bấm để thiết lập',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openGeminiSettingsDialog,
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.notifications_active_outlined, color: Color(0xFFD97706)),
                title: const Text('Nhắc lịch họp & hạn công việc'),
                subtitle: const Text('Thông báo chính xác trước giờ họp, đúng giờ họp & trước 1 giờ đến hạn'),
                value: s.notificationsEnabled,
                onChanged: (v) => s.toggleNotifications(v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.today_outlined, color: Color(0xFF2563EB)),
                title: const Text('Rà soát công việc hằng ngày'),
                subtitle: const Text('Tự gửi thông báo tổng hợp mỗi ngày — bấm vào mở Rà soát công việc'),
                value: s.dailyReviewEnabled,
                onChanged: s.notificationsEnabled
                    ? (v) => s.updateDailyReviewSettings(enabled: v)
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.access_time, color: Color(0xFF2563EB)),
                title: const Text('Giờ gửi thông báo rà soát hằng ngày'),
                subtitle: Text('Đang đặt: ${s.dailyReviewTime} mỗi ngày'),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                enabled: s.notificationsEnabled && s.dailyReviewEnabled,
                onTap: () async {
                  final parts = s.dailyReviewTime.split(':');
                  final init = TimeOfDay(
                    hour: parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 7) : 7,
                    minute: parts.length > 1 ? (int.tryParse(parts[1]) ?? 30) : 30,
                  );
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: init,
                    builder: (c, child) => MediaQuery(
                      data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
                      child: child!,
                    ),
                  );
                  if (picked != null) {
                    final hhmm =
                        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                    await s.updateDailyReviewSettings(timeHhmm: hhmm);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Đã đặt lịch rà soát hằng ngày lúc $hhmm')),
                      );
                    }
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.notification_add_outlined),
                title: const Text('Kiểm tra & gửi thông báo thử (mở Rà soát)'),
                subtitle: const Text('Cấp quyền báo thức chính xác & xem số lịch nhắc đang chờ'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await NotificationService.instance.ensurePermissions();
                  await s.rescheduleNotifications();
                  await NotificationService.instance.scheduleTestIn30Seconds();
                  await NotificationService.instance.showTestNotification(payload: 'review');
                  final items = await NotificationService.instance.getPendingSummaries();
                  final err = NotificationService.instance.lastError;
                  if (context.mounted) {
                    showDialog<void>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: Text('Lịch nhắc đang chờ (${items.length})'),
                        content: SingleChildScrollView(
                          child: Text(
                            [
                              if (err != null && err.isNotEmpty) '⚠️ $err\n',
                              if (items.isEmpty)
                                'Chưa có lịch nhắc nào trong hàng đợi (kiểm tra quyền Thông báo & Báo thức chính xác trong Cài đặt điện thoại).'
                              else
                                items.take(12).map((x) => '• $x').join('\n'),
                            ].join('\n'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dCtx),
                            child: const Text('Đóng'),
                          ),
                        ],
                      ),
                    );
                  }
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.dark_mode_outlined),
                title: const Text('Giao diện tối (Dark Mode)'),
                value: s.isDark,
                onChanged: (v) => s.toggleDarkMode(v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Quản Lý Công Việc Mobile'),
                subtitle: Text('Phiên bản $kAppVersion • Phát hành $kAppReleaseDate\nĐồng bộ 2 chiều với Quản Lý Công Việc Windows'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout, color: Color(0xFFDC2626)),
                title: const Text('Đăng xuất / Đổi tài khoản Supabase', style: TextStyle(color: Color(0xFFDC2626))),
                onTap: () => s.logout(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
