import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import '../gemini_audio_service.dart';
import '../models.dart';
import '../supabase_service.dart';

class VoiceJournalSheet extends StatefulWidget {
  final SupabaseService service;
  const VoiceJournalSheet({super.key, required this.service});

  @override
  State<VoiceJournalSheet> createState() => _VoiceJournalSheetState();
}

class _VoiceJournalSheetState extends State<VoiceJournalSheet> {
  final AudioRecorder _recorder = AudioRecorder();
  final TextEditingController _topicCtrl = TextEditingController();
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();
  final TextEditingController _inlineKeyCtrl = TextEditingController();

  bool _isRecording = false;
  bool _isPaused = false;
  bool _isAnalyzing = false;
  bool _isSaving = false;
  bool _createExtractedTasks = true;

  String _mode = 'minutes'; // 'minutes' | 'summary'
  String _noteType = 'Ghi chú họp';
  String? _recordedPath;
  int _elapsedSeconds = 0;
  int _fileSizeBytes = 0;
  double _ampLevel = 0.0;
  String? _errorMsg;

  Timer? _timer;
  List<ExtractedVoiceTask> _extractedTasks = [];
  bool _hasResult = false;

  @override
  void initState() {
    super.initState();
    _inlineKeyCtrl.text = widget.service.geminiApiKey;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    _topicCtrl.dispose();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    _inlineKeyCtrl.dispose();
    super.dispose();
  }

  String _fmtDuration(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _startRecording() async {
    setState(() => _errorMsg = null);
    try {
      final permitted = await _recorder.hasPermission();
      if (!permitted) {
        setState(() => _errorMsg = 'Ứng dụng chưa được cấp quyền Micro. Vui lòng cấp quyền ghi âm để tiếp tục.');
        return;
      }

      // Xóa tệp tạm cũ nếu có
      await _cleanupTempFile();

      final dir = await getTemporaryDirectory();
      final outPath = '${dir.path}/qlcv_rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 48000,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: outPath,
      );

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
        if (!mounted || !_isRecording || _isPaused) return;
        double level = 0.1;
        try {
          final amp = await _recorder.getAmplitude();
          level = ((amp.current + 50) / 50).clamp(0.05, 1.0);
        } catch (_) {}
        if (mounted) {
          setState(() {
            _elapsedSeconds += 1;
            _ampLevel = level;
          });
        }
      });

      setState(() {
        _isRecording = true;
        _isPaused = false;
        _recordedPath = null;
        _elapsedSeconds = 0;
        _fileSizeBytes = 0;
        _ampLevel = 0.15;
        _hasResult = false;
        _extractedTasks = [];
      });
    } catch (e) {
      setState(() => _errorMsg = 'Không thể bắt đầu ghi âm: $e');
    }
  }

  Future<void> _togglePause() async {
    if (!_isRecording) return;
    try {
      if (_isPaused) {
        await _recorder.resume();
        setState(() => _isPaused = false);
      } else {
        await _recorder.pause();
        setState(() {
          _isPaused = true;
          _ampLevel = 0.0;
        });
      }
    } catch (e) {
      setState(() => _errorMsg = 'Lỗi tạm dừng/tiếp tục: $e');
    }
  }

  Future<void> _stopRecording() async {
    if (!_isRecording) return;
    _timer?.cancel();
    try {
      final path = await _recorder.stop();
      int size = 0;
      if (path != null && await File(path).exists()) {
        size = await File(path).length();
      }
      setState(() {
        _isRecording = false;
        _isPaused = false;
        _ampLevel = 0.0;
        _recordedPath = path;
        _fileSizeBytes = size;
      });
    } catch (e) {
      setState(() {
        _isRecording = false;
        _isPaused = false;
        _errorMsg = 'Lỗi dừng ghi âm: $e';
      });
    }
  }

  Future<void> _cleanupTempFile() async {
    final p = _recordedPath;
    if (p != null && p.isNotEmpty) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> _analyzeWithAi() async {
    final path = _recordedPath;
    if (path == null || path.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng ghi âm trước khi phân tích.');
      return;
    }

    String key = widget.service.geminiApiKey.trim();
    if (key.isEmpty && _inlineKeyCtrl.text.trim().isNotEmpty) {
      key = _inlineKeyCtrl.text.trim();
      await widget.service.saveGeminiSettings(
        apiKey: key,
        model: widget.service.geminiModel,
      );
    }
    if (key.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng nhập Gemini API Key bên dưới (hoặc trong tab Cài đặt) để chuyển ghi âm thành biên bản.');
      return;
    }

    setState(() {
      _isAnalyzing = true;
      _errorMsg = null;
    });

    try {
      final res = await GeminiAudioService.analyzeAudio(
        audioPath: path,
        apiKey: key,
        model: widget.service.geminiModel,
        mode: _mode,
        topicHint: _topicCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _titleCtrl.text = res.suggestedTitle;
        _bodyCtrl.text = res.content;
        _noteType = _mode == 'minutes' ? 'Ghi chú họp' : 'Nhật ký ngày';
        _extractedTasks = res.tasks;
        _hasResult = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  Future<void> _saveToJournal() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng nhập tiêu đề nhật ký.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMsg = null;
    });

    try {
      final note = DailyNoteItem(
        id: generateUuidV4(),
        ngayGhi: todayIso(),
        tieuDe: title,
        loai: _noteType,
        noiDung: body,
        ghim: false,
      );
      await widget.service.upsertNote(note);

      int createdTasks = 0;
      if (_createExtractedTasks) {
        for (final t in _extractedTasks.where((e) => e.selected)) {
          final task = TaskItem(
            id: generateUuidV4(),
            tenNhiemVu: t.tenNhiemVu,
            noiDung: t.ghiChu.isNotEmpty ? '${t.ghiChu}\n(Trích từ: $title)' : 'Trích từ ghi âm: $title',
            vaiTro: t.vaiTro,
            mucUuTien: t.mucUuTien,
            ngayBatDau: todayIso(),
            hanHoanThanh: t.hanHoanThanh,
            trangThai: 'Chưa làm',
            phanTramTienDo: 0,
          );
          await widget.service.upsertTask(task);
          createdTasks += 1;
        }
      }

      await _cleanupTempFile();
      if (!mounted) return;
      Navigator.pop(context, createdTasks > 0 ? 'Đã lưu nhật ký và tạo $createdTasks công việc.' : 'Đã lưu vào Sổ Nhật ký & đồng bộ Supabase.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = 'Lỗi lưu dữ liệu: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = widget.service.geminiApiKey.trim().isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.90,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.mic, color: Color(0xFFDC2626)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Ghi âm -> Biên bản / Tóm tắt AI',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _isRecording || _isAnalyzing
                        ? null
                        : () async {
                            await _cleanupTempFile();
                            if (context.mounted) Navigator.pop(context);
                          },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _topicCtrl,
                enabled: !_isAnalyzing,
                decoration: const InputDecoration(
                  labelText: 'Chủ đề cuộc họp / ghi chú (không bắt buộc)',
                  hintText: 'VD: Giao ban tuần, Họp thẩm định hồ sơ...',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              // Khung điều khiển ghi âm
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _isRecording
                      ? const Color(0xFFFEF2F2)
                      : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _isRecording ? const Color(0xFFFCA5A5) : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      _fmtDuration(_elapsedSeconds),
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                        color: _isRecording ? const Color(0xFFDC2626) : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _isRecording
                          ? (_isPaused ? 'Đang tạm dừng ghi âm...' : 'Đang ghi âm trực tiếp (AAC 16kHz)...')
                          : (_recordedPath != null
                              ? 'Đã ghi xong • Dung lượng: ${_fmtSize(_fileSizeBytes)}'
                              : 'Bấm nút bên dưới để bắt đầu ghi âm'),
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    if (_isRecording) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: _isPaused ? 0.0 : _ampLevel,
                          minHeight: 6,
                          color: const Color(0xFFDC2626),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!_isRecording)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFDC2626),
                            ),
                            onPressed: _isAnalyzing ? null : _startRecording,
                            icon: const Icon(Icons.fiber_manual_record),
                            label: Text(_recordedPath == null ? 'Bắt đầu ghi âm' : 'Ghi âm lại'),
                          )
                        else ...[
                          OutlinedButton.icon(
                            onPressed: _togglePause,
                            icon: Icon(_isPaused ? Icons.play_arrow : Icons.pause),
                            label: Text(_isPaused ? 'Tiếp tục' : 'Tạm dừng'),
                          ),
                          const SizedBox(width: 10),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF1E3A8A),
                            ),
                            onPressed: _stopRecording,
                            icon: const Icon(Icons.stop),
                            label: const Text('Dừng ghi âm'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              if (_recordedPath != null && !_isRecording) ...[
                const SizedBox(height: 12),
                const Text('Chọn kiểu chuyển đổi AI:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(child: Text('Biên bản cuộc họp')),
                        selected: _mode == 'minutes',
                        onSelected: _isAnalyzing ? null : (_) => setState(() => _mode = 'minutes'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(child: Text('Tóm tắt nhanh')),
                        selected: _mode == 'summary',
                        onSelected: _isAnalyzing ? null : (_) => setState(() => _mode = 'summary'),
                      ),
                    ),
                  ],
                ),
                if (!hasKey) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _inlineKeyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Gemini API Key (lưu tự động cho lần sau)',
                      hintText: 'Dán AIza... vào đây',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _isAnalyzing ? null : _analyzeWithAi,
                  icon: _isAnalyzing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.auto_awesome),
                  label: Text(
                    _isAnalyzing
                        ? 'Đang gửi ghi âm lên Gemini AI...'
                        : (_mode == 'minutes' ? 'Chuyển thành Biên bản cuộc họp' : 'Tóm tắt nhanh bằng AI'),
                  ),
                ),
              ],

              if (_errorMsg != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorMsg!,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
                  ),
                ),
              ],

              if (_hasResult) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 8),
                const Text(
                  'Kết quả AI (có thể chỉnh sửa trước khi lưu):',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tiêu đề Nhật ký / Biên bản *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: kNoteTypes.contains(_noteType) ? _noteType : 'Ghi chú họp',
                  decoration: const InputDecoration(labelText: 'Phân loại', border: OutlineInputBorder()),
                  items: kNoteTypes.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                  onChanged: (v) => setState(() => _noteType = v ?? 'Ghi chú họp'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _bodyCtrl,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung biên bản / tóm tắt',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                if (_extractedTasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _createExtractedTasks,
                    onChanged: (v) => setState(() => _createExtractedTasks = v ?? false),
                    title: Text(
                      'Tạo thêm ${_extractedTasks.where((e) => e.selected).length} công việc AI phát hiện được',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_createExtractedTasks)
                    ..._extractedTasks.map(
                      (t) => CheckboxListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.only(left: 12),
                        value: t.selected,
                        onChanged: (v) => setState(() => t.selected = v ?? false),
                        title: Text(t.tenNhiemVu, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          '${t.mucUuTien} • ${t.vaiTro}${t.hanHoanThanh.isNotEmpty ? ' • Hạn ${formatDateVn(t.hanHoanThanh)}' : ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _isSaving ? null : _saveToJournal,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.save_outlined),
                  label: const Text('Lưu vào Sổ Nhật ký'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
