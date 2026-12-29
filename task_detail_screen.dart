import 'package:flutter/material.dart';
import '../models.dart';
import '../supabase_service.dart';

class TaskDetailScreen extends StatefulWidget {
  final SupabaseService service;
  final TaskItem? existingTask;
  final String? initialSubtaskId;

  const TaskDetailScreen({
    super.key,
    required this.service,
    this.existingTask,
    this.initialSubtaskId,
  });

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  late final bool _isNew;
  late final String _taskId;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _productCtrl;
  late final TextEditingController _gioCtrl;
  late final TextEditingController _donViCtrl;

  late String _status;
  late String _priority;
  late String _role;
  late String _startDate;
  late String _deadline;
  late int _progress;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final t = widget.existingTask;
    _isNew = t == null;
    _taskId = t?.id ?? generateUuidV4();
    _titleCtrl = TextEditingController(text: t?.tenNhiemVu ?? '');
    _groupCtrl = TextEditingController(text: t?.nhomCongViec ?? '');
    _descCtrl = TextEditingController(text: t?.noiDung ?? '');
    _productCtrl = TextEditingController(text: t?.sanPhamYeuCau ?? '');
    _gioCtrl = TextEditingController(text: t?.gioHan ?? '');
    _donViCtrl = TextEditingController(text: t?.donViGiao ?? '');

    _status = kStatuses.contains(t?.trangThai) ? t!.trangThai : 'Chưa làm';
    _priority = kPriorities.contains(t?.mucUuTien) ? t!.mucUuTien : 'Trung bình';
    _role = kRoles.contains(t?.vaiTro) ? t!.vaiTro : 'Chủ trì';
    _startDate = t?.ngayBatDau ?? todayIso();
    _deadline = t?.hanHoanThanh ?? '';
    _progress = t?.phanTramTienDo ?? 0;

    if (widget.initialSubtaskId != null && !_isNew) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final subs = widget.service.subtasksFor(_taskId);
        final match = subs.where((s) => s.id == widget.initialSubtaskId);
        if (match.isNotEmpty) {
          _openSubtaskEditor(match.first);
        }
      });
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _groupCtrl.dispose();
    _descCtrl.dispose();
    _productCtrl.dispose();
    _gioCtrl.dispose();
    _donViCtrl.dispose();
    super.dispose();
  }

  void _syncStatusFromProgress(int pct) {
    _progress = pct.clamp(0, 100);
    if (_progress == 100) {
      _status = 'Hoàn thành';
    } else if (_progress == 0 && _status == 'Hoàn thành') {
      _status = 'Chưa làm';
    } else if (_progress > 0 && (_status == 'Chưa làm' || _status == 'Hoàn thành')) {
      _status = 'Đang làm';
    }
  }

  void _syncProgressFromStatus(String st) {
    _status = st;
    if (st == 'Hoàn thành') {
      _progress = 100;
    } else if (st == 'Chưa làm') {
      _progress = 0;
    } else if (st == 'Đang làm' && (_progress == 0 || _progress == 100)) {
      _progress = 50;
    }
  }

  Future<void> _pickDate(bool isStart) async {
    DateTime init = DateTime.now();
    final cur = isStart ? _startDate : _deadline;
    if (cur.length >= 10) {
      final parsed = DateTime.tryParse(cur.substring(0, 10));
      if (parsed != null) init = parsed;
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      final iso =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      setState(() {
        if (isStart) {
          _startDate = iso;
        } else {
          _deadline = iso;
        }
      });
    }
  }

  Future<void> _saveTask() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tên công việc không được để trống.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final item = TaskItem(
        id: _taskId,
        maViec: widget.existingTask?.maViec ?? '',
        tenNhiemVu: title,
        noiDung: _descCtrl.text.trim(),
        donViGiao: _donViCtrl.text.trim(),
        vaiTro: _role,
        mucUuTien: _priority,
        ngayBatDau: _startDate,
        hanHoanThanh: _deadline,
        gioHan: _gioCtrl.text.trim(),
        lapLai: widget.existingTask?.lapLai ?? 'Không',
        nhomCongViec: _groupCtrl.text.trim(),
        thuTu: widget.existingTask?.thuTu ?? (widget.service.tasks.length + 1),
        sanPhamYeuCau: _productCtrl.text.trim(),
        trangThai: _status,
        phanTramTienDo: _progress,
        ketQuaMoiNhat: widget.existingTask?.ketQuaMoiNhat ?? '',
      );
      await widget.service.upsertTask(item);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_isNew ? 'Đã tạo công việc mới.' : 'Đã lưu thay đổi.')),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi lưu: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa công việc?'),
        content: const Text('Công việc sẽ được đánh dấu xóa và đồng bộ lên Supabase.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.service.deleteTask(_taskId);
      if (mounted) Navigator.pop(context, true);
    }
  }

  Future<void> _openSubtaskEditor([SubtaskItem? existing]) async {
    final titleCtrl = TextEditingController(text: existing?.tieuDe ?? '');
    final productCtrl = TextEditingController(text: existing?.sanPham ?? '');
    final noteCtrl = TextEditingController(text: existing?.ghiChu ?? '');
    String st = kStatuses.contains(existing?.trangThai) ? existing!.trangThai : 'Chưa làm';
    String prio = kPriorities.contains(existing?.mucUuTien) ? existing!.mucUuTien : _priority;
    String role = kRoles.contains(existing?.vaiTro) ? existing!.vaiTro : _role;
    String dl = existing?.hanHoanThanh ?? _deadline;
    int pct = existing?.phanTramTienDo ?? 0;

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
                        existing == null ? 'Thêm bước nhỏ mới' : 'Sửa chi tiết bước nhỏ',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (existing != null)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                        onPressed: () async {
                          await widget.service.deleteSubtask(existing);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) setState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung bước nhỏ *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: role,
                        decoration: const InputDecoration(labelText: 'Vai trò', border: OutlineInputBorder()),
                        items: kRoles.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) => setModal(() => role = v ?? 'Chủ trì'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: prio,
                        decoration: const InputDecoration(labelText: 'Ưu tiên', border: OutlineInputBorder()),
                        items: kPriorities.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) => setModal(() => prio = v ?? 'Trung bình'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event, size: 18),
                        label: Text(dl.isEmpty ? 'Chọn hạn HT' : 'Hạn: ${formatDateVn(dl)}'),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: DateTime.tryParse(dl) ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) {
                            setModal(() {
                              dl =
                                  '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: st,
                        decoration: const InputDecoration(labelText: 'Trạng thái', border: OutlineInputBorder()),
                        items: kStatuses.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setModal(() {
                            st = v;
                            if (v == 'Hoàn thành') pct = 100;
                            if (v == 'Chưa làm') pct = 0;
                            if (v == 'Đang làm' && (pct == 0 || pct == 100)) pct = 50;
                          });
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Tiến độ: $pct%', style: const TextStyle(fontWeight: FontWeight.w600)),
                    Expanded(
                      child: Slider(
                        value: pct.toDouble(),
                        min: 0,
                        max: 100,
                        divisions: 20,
                        onChanged: (v) => setModal(() {
                          pct = v.round();
                          if (pct == 100) {
                            st = 'Hoàn thành';
                          } else if (pct == 0 && st == 'Hoàn thành') {
                            st = 'Chưa làm';
                          } else if (pct > 0 && (st == 'Chưa làm' || st == 'Hoàn thành')) {
                            st = 'Đang làm';
                          }
                        }),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: productCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Sản phẩm (số hiệu, ngày, trích yếu văn bản...)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Ghi chú',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () async {
                    final t = titleCtrl.text.trim();
                    if (t.isEmpty) return;
                    final item = SubtaskItem(
                      id: existing?.id ?? generateUuidV4(),
                      nhiemVuId: _taskId,
                      tieuDe: t,
                      daXong: st == 'Hoàn thành' || pct == 100,
                      thuTu: existing?.thuTu ?? (widget.service.subtasksFor(_taskId).length + 1),
                      vaiTro: role,
                      mucUuTien: prio,
                      ngayBatDau: existing?.ngayBatDau ?? todayIso(),
                      hanHoanThanh: dl,
                      trangThai: st,
                      phanTramTienDo: pct,
                      sanPham: productCtrl.text.trim(),
                      ghiChu: noteCtrl.text.trim(),
                    );
                    await widget.service.upsertSubtask(item);
                    final updatedParent = widget.service.tasks.where((x) => x.id == _taskId);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted && updatedParent.isNotEmpty) {
                      setState(() {
                        _progress = updatedParent.first.phanTramTienDo;
                        _status = updatedParent.first.trangThai;
                      });
                    }
                  },
                  child: const Text('Lưu bước nhỏ'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openAddLog() async {
    final contentCtrl = TextEditingController();
    final issueCtrl = TextEditingController();
    final productCtrl = TextEditingController(text: _productCtrl.text);
    int pct = _progress;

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
                const Text(
                  'Ghi nhận kết quả / tiến độ hôm nay',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: contentCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung kết quả đạt được *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: productCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Sản phẩm / Số văn bản (nếu có)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: issueCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Vướng mắc / Đề xuất (nếu có)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Tiến độ sau cập nhật: $pct%', style: const TextStyle(fontWeight: FontWeight.w600)),
                    Expanded(
                      child: Slider(
                        value: pct.toDouble(),
                        min: 0,
                        max: 100,
                        divisions: 20,
                        onChanged: (v) => setModal(() => pct = v.round()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () async {
                    final txt = contentCtrl.text.trim();
                    if (txt.isEmpty) return;
                    final log = ResultLogItem(
                      id: generateUuidV4(),
                      nhiemVuId: _taskId,
                      ngayCapNhat: todayIso(),
                      noiDungKetQua: txt,
                      vuongMac: issueCtrl.text.trim(),
                      sanPham: productCtrl.text.trim(),
                      tienDoSauCapNhat: pct,
                    );
                    await widget.service.addResultLog(log);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      setState(() {
                        _syncStatusFromProgress(pct);
                        if (productCtrl.text.trim().isNotEmpty) {
                          _productCtrl.text = productCtrl.text.trim();
                        }
                      });
                    }
                  },
                  child: const Text('Lưu nhật ký kết quả'),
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
    final subs = _isNew ? <SubtaskItem>[] : widget.service.subtasksFor(_taskId);
    final logs = _isNew ? <ResultLogItem>[] : widget.service.logsFor(_taskId);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Thêm công việc mới' : 'Chi tiết công việc'),
        actions: [
          if (!_isNew)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Xóa công việc',
              onPressed: _confirmDelete,
            ),
          TextButton.icon(
            onPressed: _saving ? null : _saveTask,
            icon: const Icon(Icons.check, color: Colors.white),
            label: const Text('LƯU', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tên công việc *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _groupCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nhóm công việc',
                      hintText: 'VD: Công tác Đấu thầu, Kế hoạch...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _priority,
                          decoration: const InputDecoration(labelText: 'Mức ưu tiên', border: OutlineInputBorder()),
                          items: kPriorities.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                          onChanged: (v) => setState(() => _priority = v ?? 'Trung bình'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _role,
                          decoration: const InputDecoration(labelText: 'Vai trò', border: OutlineInputBorder()),
                          items: kRoles.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                          onChanged: (v) => setState(() => _role = v ?? 'Chủ trì'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.play_arrow_outlined, size: 18),
                          label: Text(_startDate.isEmpty ? 'Ngày giao' : 'Giao: ${formatDateVn(_startDate)}'),
                          onPressed: () => _pickDate(true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.event, size: 18),
                          label: Text(_deadline.isEmpty ? 'Chọn hạn HT' : 'Hạn: ${formatDateVn(_deadline)}'),
                          onPressed: () => _pickDate(false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _status,
                          decoration: const InputDecoration(labelText: 'Trạng thái', border: OutlineInputBorder()),
                          items: kStatuses.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _syncProgressFromStatus(v));
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 126,
                        child: TextField(
                          controller: _gioCtrl,
                          readOnly: true,
                          onTap: () async {
                            TimeOfDay init = const TimeOfDay(hour: 16, minute: 30);
                            final parts = _gioCtrl.text.trim().split(':');
                            if (parts.length == 2) {
                              final h = int.tryParse(parts[0]);
                              final m = int.tryParse(parts[1]);
                              if (h != null && m != null && h >= 0 && h <= 23 && m >= 0 && m <= 59) {
                                init = TimeOfDay(hour: h, minute: m);
                              }
                            }
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: init,
                              builder: (ctx, child) => MediaQuery(
                                data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
                                child: child!,
                              ),
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _gioCtrl.text =
                                    '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                              });
                            }
                          },
                          decoration: InputDecoration(
                            labelText: 'Giờ hạn',
                            hintText: 'Chọn giờ',
                            border: const OutlineInputBorder(),
                            suffixIcon: _gioCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 16),
                                    onPressed: () => setState(() => _gioCtrl.clear()),
                                  )
                                : const Icon(Icons.access_time, size: 18),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('Tiến độ: $_progress%', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Expanded(
                        child: Slider(
                          value: _progress.toDouble(),
                          min: 0,
                          max: 100,
                          divisions: 20,
                          onChanged: (v) => setState(() => _syncStatusFromProgress(v.round())),
                        ),
                      ),
                    ],
                  ),
                  TextField(
                    controller: _productCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Sản phẩm yêu cầu / Văn bản ban hành',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _donViCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Đơn vị giao / Phối hợp',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _descCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Nội dung / Mô tả chi tiết',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!_isNew) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  'Bước nhỏ (${subs.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: () => _openSubtaskEditor(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Thêm bước nhỏ'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (subs.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Chưa có bước nhỏ nào. Bấm "Thêm bước nhỏ" để chia nhỏ công việc.'),
                ),
              )
            else
              ...subs.map((s) {
                final diff = daysUntilDeadline(s.hanHoanThanh);
                final isOver = !s.daXong && diff != null && diff < 0;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Checkbox(
                      value: s.daXong,
                      onChanged: (val) async {
                        final done = val ?? false;
                        s.daXong = done;
                        s.trangThai = done ? 'Hoàn thành' : 'Đang làm';
                        s.phanTramTienDo = done ? 100 : 50;
                        await widget.service.upsertSubtask(s);
                        final parent = widget.service.tasks.where((x) => x.id == _taskId);
                        if (mounted && parent.isNotEmpty) {
                          setState(() {
                            _progress = parent.first.phanTramTienDo;
                            _status = parent.first.trangThai;
                          });
                        }
                      },
                    ),
                    title: Text(
                      s.tieuDe,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        decoration: s.daXong ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s.vaiTro} • ${s.phanTramTienDo}%${s.hanHoanThanh.isNotEmpty ? ' • Hạn: ${formatDateVn(s.hanHoanThanh)}' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isOver ? const Color(0xFFDC2626) : null,
                            fontWeight: isOver ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        if (s.sanPham.isNotEmpty)
                          Text(
                            'SP: ${s.sanPham}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF1E3A8A)),
                          ),
                      ],
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _openSubtaskEditor(s),
                  ),
                );
              }),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  'Nhật ký kết quả (${logs.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: _openAddLog,
                  icon: const Icon(Icons.edit_note, size: 18),
                  label: const Text('Ghi nhận KQ'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (logs.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Chưa có lịch sử cập nhật tiến độ.'),
                ),
              )
            else
              ...logs.map(
                (l) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(l.noiDungKetQua),
                    subtitle: Text(
                      '${formatDateVn(l.ngayCapNhat)} • Tiến độ: ${l.tienDoSauCapNhat}%${l.sanPham.isNotEmpty ? '\nSản phẩm: ${l.sanPham}' : ''}${l.vuongMac.isNotEmpty ? '\nVướng mắc: ${l.vuongMac}' : ''}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
