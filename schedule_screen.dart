import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import '../gemini_audio_service.dart';
import '../models.dart';
import '../supabase_service.dart';
import 'task_detail_screen.dart';
import 'voice_journal_sheet.dart';

class ScheduleScreen extends StatefulWidget {
  final SupabaseService service;
  final bool openVoiceOnStart;
  final bool openAddOnStart;

  const ScheduleScreen({
    super.key,
    required this.service,
    this.openVoiceOnStart = false,
    this.openAddOnStart = false,
  });

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _quickScope = 'all'; // 'week' | 'month' | 'all' | 'custom'
  String _timeMode = 'all'; // 'all' | 'day' | 'month' | 'quarter' | 'year'
  String _filterDayIso = todayIso();
  int _filterYear = DateTime.now().year;
  int _filterMonth = DateTime.now().month;
  int _filterQuarter = ((DateTime.now().month - 1) ~/ 3) + 1;
  String _filterType = 'Tất cả';
  bool _hideCompletedSchedules = false;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onServiceChanged);
    if (widget.openVoiceOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openVoiceScheduleSheet();
      });
    } else if (widget.openAddOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openEditor();
      });
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_onServiceChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openVoiceMinutesForMeeting(ScheduleItem sc) async {
    final msg = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => VoiceJournalSheet(
        service: widget.service,
        initialTopic: sc.tieuDe,
      ),
    );
    if (mounted && msg != null && msg.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  TaskItem? _findTaskById(String? taskId) {
    if (taskId == null || taskId.trim().isEmpty) return null;
    for (final t in widget.service.tasks) {
      if (!t.isDeleted && t.id == taskId) return t;
    }
    return null;
  }

  Future<void> _openLinkedTask(TaskItem task) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TaskDetailScreen(
          service: widget.service,
          existingTask: task,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<String?> _pickTime24(BuildContext ctx, String currentHhmm, {int defHour = 8, int defMin = 30}) async {
    TimeOfDay init = TimeOfDay(hour: defHour, minute: defMin);
    final parts = currentHhmm.trim().split(':');
    if (parts.length == 2) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h != null && m != null && h >= 0 && h <= 23 && m >= 0 && m <= 59) {
        init = TimeOfDay(hour: h, minute: m);
      }
    }
    final picked = await showTimePicker(
      context: ctx,
      initialTime: init,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return null;
    return '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _openEditor([ScheduleItem? existing]) async {
    final titleCtrl = TextEditingController(text: existing?.tieuDe ?? '');
    final locCtrl = TextEditingController(text: existing?.diaDiem ?? '');
    final hostCtrl = TextEditingController(text: existing?.chuTri ?? '');
    final partCtrl = TextEditingController(text: existing?.thanhPhan ?? '');
    final prepCtrl = TextEditingController(text: existing?.noiDungChuanBi ?? '');
    String startTime = (existing?.gioBatDau ?? '').trim().isNotEmpty ? existing!.gioBatDau.trim() : '08:30';
    String endTime = (existing?.gioKetThuc ?? '').trim();
    String? timeErr;

    String loai = kScheduleTypes.contains(existing?.loai) ? existing!.loai : 'Họp';
    String ngay = existing?.ngay ?? todayIso();
    int lead = kScheduleRemindOptions.contains(existing?.nhacTruocPhut) ? existing!.nhacTruocPhut : 15;
    String status = kScheduleStatuses.contains(existing?.trangThai) ? existing!.trangThai : 'Sắp diễn ra';
    final activeTasks = widget.service.tasks.where((t) => !t.isDeleted).toList();
    String linkedTaskId = (existing?.nhiemVuId ?? '').trim();
    if (linkedTaskId.isNotEmpty && !activeTasks.any((t) => t.id == linkedTaskId)) {
      linkedTaskId = '';
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 14,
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
                        existing == null ? 'Thêm lịch công tác / họp' : 'Sửa lịch',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (existing != null)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                        onPressed: () async {
                          await widget.service.deleteSchedule(existing.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
                if (existing == null) ...[
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openVoiceScheduleSheet();
                    },
                    icon: const Icon(Icons.mic, size: 18, color: Color(0xFFDC2626)),
                    label: const Text('Nói để AI tự tạo lịch nhanh'),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tiêu đề cuộc họp / công tác *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: loai,
                        decoration: const InputDecoration(labelText: 'Loại', border: OutlineInputBorder(), isDense: true),
                        items: kScheduleTypes.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) => setModal(() => loai = v ?? 'Họp'),
                      ),
                    ),
                    const SizedBox(width: 8),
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
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12)),
                        icon: const Icon(Icons.schedule, size: 17),
                        label: Text('Từ $startTime', style: const TextStyle(fontSize: 13)),
                        onPressed: () async {
                          final picked = await _pickTime24(ctx, startTime);
                          if (picked != null) {
                            setModal(() {
                              startTime = picked;
                              timeErr = null;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12)),
                        icon: Icon(endTime.isEmpty ? Icons.schedule_outlined : Icons.close, size: 16),
                        label: Text(endTime.isEmpty ? 'Đến (--:--)' : 'Đến $endTime', style: const TextStyle(fontSize: 13)),
                        onPressed: () async {
                          final picked = await _pickTime24(ctx, endTime.isNotEmpty ? endTime : startTime, defHour: 10, defMin: 0);
                          if (picked != null) {
                            setModal(() {
                              endTime = picked;
                              timeErr = null;
                            });
                          }
                        },
                        onLongPress: () => setModal(() => endTime = ''),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 105,
                      child: DropdownButtonFormField<int>(
                        value: lead,
                        decoration: const InputDecoration(labelText: 'Nhắc', border: OutlineInputBorder(), isDense: true),
                        items: kScheduleRemindOptions
                            .map((m) => DropdownMenuItem(value: m, child: Text(m == 0 ? 'Tắt' : '${m}p')))
                            .toList(),
                        onChanged: (v) => setModal(() => lead = v ?? 15),
                      ),
                    ),
                  ],
                ),
                if (timeErr != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(timeErr!, style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: locCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Địa điểm / Phòng họp',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: hostCtrl,
                        decoration: const InputDecoration(labelText: 'Chủ trì', border: OutlineInputBorder(), isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: status,
                        decoration: const InputDecoration(labelText: 'Trạng thái', border: OutlineInputBorder(), isDense: true),
                        items: kScheduleStatuses.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) => setModal(() => status = v ?? 'Sắp diễn ra'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: partCtrl,
                  decoration: const InputDecoration(labelText: 'Thành phần tham dự', border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: linkedTaskId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Gắn công việc liên quan',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('(Không gắn công việc)')),
                    ...activeTasks.take(100).map(
                          (t) => DropdownMenuItem(
                            value: t.id,
                            child: Text(
                              '${t.tenNhiemVu} (${t.phanTramTienDo}%)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                  ],
                  onChanged: (v) => setModal(() => linkedTaskId = v ?? ''),
                ),
                if (linkedTaskId.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final lt = _findTaskById(linkedTaskId);
                      if (lt == null) return const SizedBox.shrink();
                      final subs = widget.service.subtasksFor(lt.id);
                      final doneSubs = subs.where((b) => b.daXong).length;
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '🔗 ${lt.tenNhiemVu}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF1E3A8A)),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${lt.trangThai} • Tiến độ: ${lt.phanTramTienDo}%'
                              '${subs.isNotEmpty ? ' • Bước nhỏ: $doneSubs/${subs.length}' : ''}'
                              '${lt.hanHoanThanh.isNotEmpty ? ' • Hạn: ${formatDateVn(lt.hanHoanThanh)}' : ''}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
                            ),
                            if (lt.ketQuaMoiNhat.trim().isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                'Kết quả mới nhất: ${lt.ketQuaMoiNhat}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _openLinkedTask(lt);
                                },
                                icon: const Icon(Icons.open_in_new, size: 15),
                                label: const Text('Mở công việc này', style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: prepCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung / Tài liệu cần chuẩn bị',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Lưu lịch công tác'),
                  onPressed: () async {
                    final t = titleCtrl.text.trim();
                    if (t.isEmpty) return;
                    if (endTime.isNotEmpty && endTime.compareTo(startTime) < 0) {
                      setModal(() => timeErr = 'Giờ kết thúc ($endTime) phải lớn hơn hoặc bằng giờ bắt đầu ($startTime).');
                      return;
                    }
                    final item = ScheduleItem(
                      id: existing?.id ?? generateUuidV4(),
                      tieuDe: t,
                      loai: loai,
                      ngay: ngay,
                      gioBatDau: startTime,
                      gioKetThuc: endTime,
                      diaDiem: locCtrl.text.trim(),
                      chuTri: hostCtrl.text.trim(),
                      thanhPhan: partCtrl.text.trim(),
                      noiDungChuanBi: prepCtrl.text.trim(),
                      nhiemVuId: linkedTaskId.isEmpty ? null : linkedTaskId,
                      nhacTruocPhut: lead,
                      trangThai: status,
                    );
                    await widget.service.upsertSchedule(item);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    titleCtrl.dispose();
    locCtrl.dispose();
    hostCtrl.dispose();
    partCtrl.dispose();
    prepCtrl.dispose();
  }

  Future<void> _openVoiceScheduleSheet() async {
    final savedCount = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _VoiceScheduleSheet(service: widget.service),
    );
    if (mounted && savedCount != null && savedCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã thêm $savedCount lịch công tác từ lời nói & cài nhắc hẹn.')),
      );
    }
  }

  Future<void> _openPasteScheduleAiSheet() async {
    final txtCtrl = TextEditingController();
    bool loading = false;
    String? err;
    List<ScheduleItem> parsed = [];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 14,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Dán lịch công tác tuần (Gemini AI)',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Dán đoạn tin nhắn/văn bản lịch họp tuần, AI sẽ tự tách thành từng lịch riêng.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: txtCtrl,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    hintText: 'Ví dụ: Sáng thứ Ba 8h30 họp giao ban phòng 302; Chiều thứ Tư 14h làm việc với...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(err!, style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                  ),
                FilledButton.icon(
                  onPressed: loading
                      ? null
                      : () async {
                          final raw = txtCtrl.text.trim();
                          if (raw.isEmpty) return;
                          setModal(() {
                            loading = true;
                            err = null;
                          });
                          try {
                            final items = await GeminiAudioService.parseSchedulesFromText(
                              apiKey: widget.service.geminiApiKey,
                              model: widget.service.geminiModel,
                              inputText: raw,
                              onModelFallback: (m) => widget.service.saveGeminiSettings(
                                apiKey: widget.service.geminiApiKey,
                                model: m,
                              ),
                            );
                            setModal(() {
                              parsed = items;
                              if (items.isEmpty) err = 'AI không tìm thấy mục lịch rõ ràng.';
                            });
                          } catch (e) {
                            setModal(() => err = e.toString().replaceFirst('Exception: ', ''));
                          } finally {
                            setModal(() => loading = false);
                          }
                        },
                  icon: loading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.auto_awesome),
                  label: const Text('Phân tích thành lịch'),
                ),
                if (parsed.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Tìm thấy ${parsed.length} mục lịch:', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  ...parsed.map((it) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_available, color: Color(0xFF2563EB)),
                        title: Text(it.tieuDe, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        subtitle: Text('${formatDateVn(it.ngay)} • ${it.gioBatDau}${it.diaDiem.isNotEmpty ? ' • ${it.diaDiem}' : ''}'),
                      )),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
                    icon: const Icon(Icons.check),
                    label: Text('Lưu tất cả (${parsed.length} lịch)'),
                    onPressed: () async {
                      for (final it in parsed) {
                        await widget.service.upsertSchedule(it);
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    txtCtrl.dispose();
  }

  Future<void> _openFilterSheet() async {
    String mode = _timeMode;
    String day = _filterDayIso;
    int year = _filterYear;
    int month = _filterMonth;
    int quarter = _filterQuarter;
    String type = _filterType;
    final curYear = DateTime.now().year;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Lọc lịch công tác', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _quickScope = 'all';
                        _timeMode = 'all';
                        _filterType = 'Tất cả';
                      });
                      Navigator.pop(ctx);
                    },
                    child: const Text('Đặt lại'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text('Phân loại:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: ['Tất cả', ...kScheduleTypes]
                    .map((t) => ChoiceChip(
                          label: Text(t),
                          selected: type == t,
                          onSelected: (_) => setModal(() => type = t),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 10),
              const Text('Lọc theo thời gian:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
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
                          label: Text(e.$2),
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
                    _timeMode = mode;
                    _filterDayIso = day;
                    _filterYear = year;
                    _filterMonth = month;
                    _filterQuarter = quarter;
                    _filterType = type;
                    if (mode != 'all') _quickScope = 'custom';
                  });
                  Navigator.pop(ctx);
                },
                child: const Text('Áp dụng bộ lọc'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final kw = removeDiacritics(_searchCtrl.text.trim());
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = today.subtract(Duration(days: today.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));

    final doneScheduleCount = s.schedules.where((sc) => !sc.isDeleted && sc.trangThai == 'Đã xong').length;
    final filtered = s.schedules.where((sc) {
      if (sc.isDeleted) return false;
      if (_hideCompletedSchedules && sc.trangThai == 'Đã xong') return false;
      if (_filterType != 'Tất cả' && sc.loai != _filterType) return false;
      if (_quickScope == 'week') {
        final dt = DateTime.tryParse(sc.ngay);
        if (dt == null) return false;
        final dOnly = DateTime(dt.year, dt.month, dt.day);
        if (dOnly.isBefore(weekStart) || dOnly.isAfter(weekEnd)) return false;
      } else if (_quickScope == 'month') {
        if (!matchesTimeFilter(sc.ngay, mode: 'month', year: now.year, month: now.month)) return false;
      } else if (_quickScope == 'custom') {
        if (!matchesTimeFilter(
          sc.ngay,
          mode: _timeMode,
          dayIso: _filterDayIso,
          year: _filterYear,
          month: _filterMonth,
          quarter: _filterQuarter,
        )) {
          return false;
        }
      }
      if (kw.isNotEmpty) {
        final hay = removeDiacritics('${sc.tieuDe} ${sc.diaDiem} ${sc.chuTri} ${sc.thanhPhan} ${sc.noiDungChuanBi}');
        if (!hay.contains(kw)) return false;
      }
      return true;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lịch công tác & họp'),
        actions: [
          IconButton(
            icon: const Icon(Icons.mic),
            tooltip: 'Nhập lịch bằng lời nói (AI)',
            onPressed: _openVoiceScheduleSheet,
          ),
          IconButton(
            icon: const Icon(Icons.paste_outlined),
            tooltip: 'Dán lịch tuần bằng AI',
            onPressed: _openPasteScheduleAiSheet,
          ),
          IconButton(
            icon: const Icon(Icons.sync),
            tooltip: 'Đồng bộ',
            onPressed: () => s.syncAll(),
          ),
        ],
      ),
      body: Column(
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
                      hintText: 'Tìm cuộc họp, địa điểm...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _openFilterSheet,
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Lọc'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in const [('all', 'Tất cả'), ('week', 'Tuần này'), ('month', 'Tháng này')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                        selected: _quickScope == item.$1,
                        onSelected: (_) => setState(() {
                          _quickScope = item.$1;
                          _timeMode = 'all';
                        }),
                      ),
                    ),
                  FilterChip(
                    avatar: Icon(
                      _hideCompletedSchedules ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                      size: 15,
                    ),
                    label: Text(
                      _hideCompletedSchedules && doneScheduleCount > 0
                          ? 'Đang ẩn đã xong ($doneScheduleCount)'
                          : 'Ẩn đã xong',
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _hideCompletedSchedules,
                    onSelected: (v) => setState(() => _hideCompletedSchedules = v),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _openVoiceScheduleSheet,
                    icon: const Icon(Icons.mic, size: 18, color: Color(0xFFDC2626)),
                    label: const Text('Nói nhập lịch (AI)', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openPasteScheduleAiSheet,
                    icon: const Icon(Icons.paste_outlined, size: 17),
                    label: const Text('Dán lịch tuần AI', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => s.syncAll(),
              child: filtered.isEmpty
                  ? ListView(
                      children: const [
                        SizedBox(height: 80),
                        Center(child: Text('Không có lịch họp / công tác trong khoảng này.')),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 84),
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final sc = filtered[idx];
                        final isDone = sc.trangThai == 'Đã xong';
                        final isToday = sc.ngay == todayIso();
                        final accent = isDone
                            ? const Color(0xFF16A34A)
                            : (isToday ? const Color(0xFFDC2626) : const Color(0xFF2563EB));
                        final gio = sc.gioKetThuc.isNotEmpty ? '${sc.gioBatDau}–${sc.gioKetThuc}' : sc.gioBatDau;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _openEditor(sc),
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
                                        child: Text(
                                          '${formatDateVn(sc.ngay)} • $gio',
                                          style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(sc.loai, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                                      ),
                                      const Spacer(),
                                      if (sc.nhacTruocPhut > 0 && !isDone)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.notifications_active_outlined, size: 14, color: Color(0xFFD97706)),
                                            const SizedBox(width: 2),
                                            Text('${sc.nhacTruocPhut}p', style: const TextStyle(fontSize: 11, color: Color(0xFFD97706))),
                                          ],
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    sc.tieuDe,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      decoration: isDone ? TextDecoration.lineThrough : null,
                                    ),
                                  ),
                                  if (sc.diaDiem.isNotEmpty || sc.chuTri.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        if (sc.diaDiem.isNotEmpty) '📍 ${sc.diaDiem}',
                                        if (sc.chuTri.isNotEmpty) '👤 ${sc.chuTri}',
                                      ].join('   '),
                                      style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                    ),
                                  ],
                                  if (sc.noiDungChuanBi.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Chuẩn bị: ${sc.noiDungChuanBi}',
                                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                  Builder(
                                    builder: (_) {
                                      final lt = _findTaskById(sc.nhiemVuId);
                                      if (lt == null) return const SizedBox.shrink();
                                      return InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () => _openLinkedTask(lt),
                                        child: Container(
                                          width: double.infinity,
                                          margin: const EdgeInsets.only(top: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEFF6FF),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFFBFDBFE)),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '🔗 ${lt.tenNhiemVu} (${lt.phanTramTienDo}% • ${lt.trangThai})',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFF1E3A8A),
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              if (lt.ketQuaMoiNhat.trim().isNotEmpty)
                                                Text(
                                                  'Kết quả: ${lt.ketQuaMoiNhat}',
                                                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                        ),
                                        onPressed: () => _openVoiceMinutesForMeeting(sc),
                                        icon: const Icon(Icons.mic, size: 15, color: Color(0xFFDC2626)),
                                        label: const Text('Ghi âm biên bản', style: TextStyle(fontSize: 12)),
                                      ),
                                      if (_findTaskById(sc.nhiemVuId) != null)
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(horizontal: 10),
                                          ),
                                          onPressed: () {
                                            final lt = _findTaskById(sc.nhiemVuId);
                                            if (lt != null) _openLinkedTask(lt);
                                          },
                                          icon: const Icon(Icons.open_in_new, size: 15, color: Color(0xFF2563EB)),
                                          label: const Text('Mở công việc', style: TextStyle(fontSize: 12)),
                                        ),
                                      if (!isDone)
                                        TextButton.icon(
                                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                          onPressed: () async {
                                            sc.trangThai = 'Đã xong';
                                            await widget.service.upsertSchedule(sc);
                                          },
                                          icon: const Icon(Icons.check_circle_outline, size: 16, color: Color(0xFF15803D)),
                                          label: const Text('Đã xong', style: TextStyle(fontSize: 12, color: Color(0xFF15803D))),
                                        ),
                                    ],
                                  ),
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
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Thêm lịch'),
      ),
    );
  }
}

class _VoiceScheduleSheet extends StatefulWidget {
  final SupabaseService service;
  const _VoiceScheduleSheet({required this.service});

  @override
  State<_VoiceScheduleSheet> createState() => _VoiceScheduleSheetState();
}

class _VoiceScheduleSheetState extends State<_VoiceScheduleSheet> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;
  bool _isAnalyzing = false;
  int _elapsed = 0;
  Timer? _timer;
  String? _audioPath;
  String? _err;
  List<ScheduleItem> _items = [];

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _toggleRecord() async {
    if (!_isRecording) {
      final ok = await _recorder.hasPermission();
      if (!ok) {
        setState(() => _err = 'Cần cấp quyền Micro để nhập lịch bằng lời nói.');
        return;
      }
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/recordings');
      if (!await dir.exists()) await dir.create(recursive: true);
      final path = '${dir.path}/qlcv_sched_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 96000,
          sampleRate: 44100,
          numChannels: 1,
          autoGain: true,
          echoCancel: false,
          noiseSuppress: false,
          androidConfig: AndroidRecordConfig(
            audioSource: AndroidAudioSource.camcorder,
          ),
        ),
        path: path,
      );
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _elapsed++);
      });
      setState(() {
        _isRecording = true;
        _elapsed = 0;
        _audioPath = path;
        _err = null;
        _items = [];
      });
    } else {
      _timer?.cancel();
      final stoppedPath = await _recorder.stop();
      setState(() {
        _isRecording = false;
        _audioPath = stoppedPath ?? _audioPath;
      });
      if (_audioPath != null) {
        await _analyze();
      }
    }
  }

  Future<void> _analyze() async {
    if (_audioPath == null) return;
    setState(() {
      _isAnalyzing = true;
      _err = null;
    });
    try {
      final parsed = await GeminiAudioService.parseSchedulesFromAudio(
        apiKey: widget.service.geminiApiKey,
        model: widget.service.geminiModel,
        audioFilePath: _audioPath!,
        onModelFallback: (m) => widget.service.saveGeminiSettings(
          apiKey: widget.service.geminiApiKey,
          model: m,
        ),
      );
      if (mounted) {
        setState(() {
          _items = parsed;
          if (parsed.isEmpty) _err = 'AI chưa nghe rõ mục lịch cụ thể. Hãy thử nói lại rõ ngày/giờ.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _err = 'Không kết nối được AI (${e.toString().replaceFirst('Exception: ', '')}). Tệp ghi âm vẫn đang được giữ trên máy.');
      }
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mm = (_elapsed ~/ 60).toString().padLeft(2, '0');
    final ss = (_elapsed % 60).toString().padLeft(2, '0');
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.mic, color: Color(0xFFDC2626)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Nhập lịch bằng lời nói (AI)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: _isRecording ? null : () => Navigator.pop(context, 0),
              ),
            ],
          ),
          const Text(
            'Ví dụ: "Sáng mai 9 giờ họp giao ban tại phòng 302 với Vụ Kế hoạch, nhắc trước 30 phút".',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 14),
          Center(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _isRecording ? const Color(0xFFB45309) : const Color(0xFFDC2626),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              ),
              onPressed: _isAnalyzing ? null : _toggleRecord,
              icon: Icon(_isRecording ? Icons.stop : Icons.mic),
              label: Text(_isRecording ? 'Dừng & Phân tích ($mm:$ss)' : 'Bắt đầu nói'),
            ),
          ),
          if (_isAnalyzing) ...[
            const SizedBox(height: 12),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('Gemini AI đang chuyển lời nói thành lịch...'),
              ],
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: 10),
            Text(_err!, style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
            if (_audioPath != null && !_isRecording && !_isAnalyzing)
              TextButton.icon(
                onPressed: _analyze,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Thử phân tích lại'),
              ),
          ],
          if (_items.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('AI đã trích xuất ${_items.length} mục lịch:', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            ..._items.map((it) => Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.event_note, color: Color(0xFF2563EB)),
                    title: Text(it.tieuDe, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: Text(
                      '${formatDateVn(it.ngay)} • ${it.gioBatDau}${it.gioKetThuc.isNotEmpty ? '-${it.gioKetThuc}' : ''}'
                      '${it.diaDiem.isNotEmpty ? ' • ${it.diaDiem}' : ''} • Nhắc ${it.nhacTruocPhut}p',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                )),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
              icon: const Icon(Icons.save_outlined),
              label: Text('Lưu ${_items.length} lịch & Bật nhắc hẹn'),
              onPressed: () async {
                for (final it in _items) {
                  await widget.service.upsertSchedule(it);
                }
                if (context.mounted) Navigator.pop(context, _items.length);
              },
            ),
          ],
        ],
      ),
    );
  }
}
