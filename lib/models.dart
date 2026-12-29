import 'dart:math';

const String kAppVersion = '2.5';
const String kAppReleaseDate = '31/12/2026';

const List<String> kStatuses = [
  'Chưa làm',
  'Đang làm',
  'Chờ duyệt',
  'Hoàn thành',
  'Tạm hoãn',
];

const List<String> kPriorities = [
  'Khẩn cấp',
  'Cao',
  'Trung bình',
  'Thấp',
];

const List<String> kRoles = [
  'Chủ trì',
  'Phối hợp',
  'Theo dõi',
];

const List<String> kNoteTypes = [
  'Nhật ký ngày',
  'Ghi chú họp',
  'Ý tưởng / Nhắc việc',
  'Tài liệu tham khảo',
];

String generateUuidV4() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int b) => b.toRadixString(16).padLeft(2, '0');
  final h = bytes.map(hex).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
}

String todayIso() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
}

String formatDateVn(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '';
  final s = iso.trim();
  if (s.length >= 10 && s[4] == '-' && s[7] == '-') {
    return '${s.substring(8, 10)}/${s.substring(5, 7)}/${s.substring(0, 4)}';
  }
  return s;
}

int? daysUntilDeadline(String? iso) {
  if (iso == null || iso.trim().length < 10) return null;
  try {
    final s = iso.trim().substring(0, 10);
    final parts = s.split('-');
    if (parts.length != 3) return null;
    final due = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return due.difference(today).inDays;
  } catch (_) {
    return null;
  }
}

String removeDiacritics(String input) {
  const src =
      'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
      'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
  const dst =
      'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
      'AAAAAAAAAAAAAAAAAEEEEEEEEEEEIIIIIOOOOOOOOOOOOOOOOOUUUUUUUUUUUYYYYYD';
  final sb = StringBuffer();
  for (final code in input.runes) {
    final ch = String.fromCharCode(code);
    final idx = src.indexOf(ch);
    sb.write(idx >= 0 ? dst[idx] : ch);
  }
  return sb.toString().toLowerCase();
}

int priorityRank(String p) {
  switch (p) {
    case 'Khẩn cấp':
      return 0;
    case 'Cao':
      return 1;
    case 'Trung bình':
      return 2;
    default:
      return 3;
  }
}

class TaskItem {
  String id;
  String maViec;
  String tenNhiemVu;
  String noiDung;
  String donViGiao;
  String vaiTro;
  String mucUuTien;
  String ngayBatDau;
  String hanHoanThanh;
  String gioHan;
  String lapLai;
  String nhomCongViec;
  int thuTu;
  String sanPhamYeuCau;
  String trangThai;
  int phanTramTienDo;
  String ketQuaMoiNhat;
  String updatedAt;
  bool isDeleted;

  TaskItem({
    required this.id,
    this.maViec = '',
    required this.tenNhiemVu,
    this.noiDung = '',
    this.donViGiao = '',
    this.vaiTro = 'Chủ trì',
    this.mucUuTien = 'Trung bình',
    this.ngayBatDau = '',
    this.hanHoanThanh = '',
    this.gioHan = '',
    this.lapLai = 'Không',
    this.nhomCongViec = '',
    this.thuTu = 0,
    this.sanPhamYeuCau = '',
    this.trangThai = 'Chưa làm',
    this.phanTramTienDo = 0,
    this.ketQuaMoiNhat = '',
    this.updatedAt = '',
    this.isDeleted = false,
  });

  factory TaskItem.fromJson(Map<String, dynamic> j) => TaskItem(
        id: (j['id'] ?? '').toString(),
        maViec: (j['ma_viec'] ?? '').toString(),
        tenNhiemVu: (j['ten_nhiem_vu'] ?? '').toString(),
        noiDung: (j['noi_dung'] ?? '').toString(),
        donViGiao: (j['don_vi_giao'] ?? '').toString(),
        vaiTro: (j['vai_tro'] ?? 'Chủ trì').toString(),
        mucUuTien: (j['muc_uu_tien'] ?? 'Trung bình').toString(),
        ngayBatDau: (j['ngay_bat_dau'] ?? '').toString(),
        hanHoanThanh: (j['han_hoan_thanh'] ?? '').toString(),
        gioHan: (j['gio_han'] ?? '').toString(),
        lapLai: (j['lap_lai'] ?? 'Không').toString(),
        nhomCongViec: (j['nhom_cong_viec'] ?? '').toString(),
        thuTu: (j['thu_tu'] is int) ? j['thu_tu'] as int : int.tryParse('${j['thu_tu'] ?? 0}') ?? 0,
        sanPhamYeuCau: (j['san_pham_yeu_cau'] ?? '').toString(),
        trangThai: (j['trang_thai'] ?? 'Chưa làm').toString(),
        phanTramTienDo: (j['phan_tram_tien_do'] is int)
            ? j['phan_tram_tien_do'] as int
            : int.tryParse('${j['phan_tram_tien_do'] ?? 0}') ?? 0,
        ketQuaMoiNhat: (j['ket_qua_moi_nhat'] ?? '').toString(),
        updatedAt: (j['updated_at'] ?? '').toString(),
        isDeleted: j['is_deleted'] == true || j['is_deleted'] == 1,
      );

  Map<String, dynamic> toSupabaseMap() => {
        'id': id,
        'ma_viec': maViec,
        'ten_nhiem_vu': tenNhiemVu,
        'noi_dung': noiDung,
        'don_vi_giao': donViGiao,
        'vai_tro': vaiTro,
        'muc_uu_tien': mucUuTien,
        'ngay_bat_dau': ngayBatDau,
        'han_hoan_thanh': hanHoanThanh,
        'gio_han': gioHan,
        'lap_lai': lapLai,
        'nhom_cong_viec': nhomCongViec,
        'thu_tu': thuTu,
        'san_pham_yeu_cau': sanPhamYeuCau,
        'trang_thai': trangThai,
        'phan_tram_tien_do': phanTramTienDo,
        'ket_qua_moi_nhat': ketQuaMoiNhat,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'is_deleted': isDeleted,
      };
}

class SubtaskItem {
  String id;
  String nhiemVuId;
  String tieuDe;
  bool daXong;
  int thuTu;
  String vaiTro;
  String mucUuTien;
  String ngayBatDau;
  String hanHoanThanh;
  String trangThai;
  int phanTramTienDo;
  String sanPham;
  String ghiChu;
  bool isDeleted;

  SubtaskItem({
    required this.id,
    required this.nhiemVuId,
    required this.tieuDe,
    this.daXong = false,
    this.thuTu = 0,
    this.vaiTro = 'Chủ trì',
    this.mucUuTien = 'Trung bình',
    this.ngayBatDau = '',
    this.hanHoanThanh = '',
    this.trangThai = 'Chưa làm',
    this.phanTramTienDo = 0,
    this.sanPham = '',
    this.ghiChu = '',
    this.isDeleted = false,
  });

  factory SubtaskItem.fromJson(Map<String, dynamic> j) {
    final done = j['da_xong'] == true || j['da_xong'] == 1;
    final st = (j['trang_thai'] ?? (done ? 'Hoàn thành' : 'Chưa làm')).toString();
    final pct = (j['phan_tram_tien_do'] is int)
        ? j['phan_tram_tien_do'] as int
        : int.tryParse('${j['phan_tram_tien_do'] ?? (done ? 100 : 0)}') ?? 0;
    return SubtaskItem(
      id: (j['id'] ?? '').toString(),
      nhiemVuId: (j['nhiem_vu_id'] ?? '').toString(),
      tieuDe: (j['tieu_de'] ?? '').toString(),
      daXong: done || st == 'Hoàn thành',
      thuTu: (j['thu_tu'] is int) ? j['thu_tu'] as int : int.tryParse('${j['thu_tu'] ?? 0}') ?? 0,
      vaiTro: (j['vai_tro'] ?? 'Chủ trì').toString(),
      mucUuTien: (j['muc_uu_tien'] ?? 'Trung bình').toString(),
      ngayBatDau: (j['ngay_bat_dau'] ?? '').toString(),
      hanHoanThanh: (j['han_hoan_thanh'] ?? '').toString(),
      trangThai: st,
      phanTramTienDo: pct,
      sanPham: (j['san_pham'] ?? '').toString(),
      ghiChu: (j['ghi_chu'] ?? '').toString(),
      isDeleted: j['is_deleted'] == true || j['is_deleted'] == 1,
    );
  }

  Map<String, dynamic> toSupabaseMap() => {
        'id': id,
        'nhiem_vu_id': nhiemVuId,
        'tieu_de': tieuDe,
        'da_xong': daXong,
        'thu_tu': thuTu,
        'vai_tro': vaiTro,
        'muc_uu_tien': mucUuTien,
        'ngay_bat_dau': ngayBatDau,
        'han_hoan_thanh': hanHoanThanh,
        'trang_thai': trangThai,
        'phan_tram_tien_do': phanTramTienDo,
        'san_pham': sanPham,
        'ghi_chu': ghiChu,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'is_deleted': isDeleted,
      };
}

class ResultLogItem {
  String id;
  String nhiemVuId;
  String ngayCapNhat;
  String noiDungKetQua;
  String vuongMac;
  String sanPham;
  int tienDoSauCapNhat;
  bool isDeleted;

  ResultLogItem({
    required this.id,
    required this.nhiemVuId,
    required this.ngayCapNhat,
    required this.noiDungKetQua,
    this.vuongMac = '',
    this.sanPham = '',
    this.tienDoSauCapNhat = 0,
    this.isDeleted = false,
  });

  factory ResultLogItem.fromJson(Map<String, dynamic> j) => ResultLogItem(
        id: (j['id'] ?? '').toString(),
        nhiemVuId: (j['nhiem_vu_id'] ?? '').toString(),
        ngayCapNhat: (j['ngay_cap_nhat'] ?? '').toString(),
        noiDungKetQua: (j['noi_dung_ket_qua'] ?? '').toString(),
        vuongMac: (j['vuong_mac'] ?? '').toString(),
        sanPham: (j['san_pham'] ?? '').toString(),
        tienDoSauCapNhat: (j['tien_do_sau_cap_nhat'] is int)
            ? j['tien_do_sau_cap_nhat'] as int
            : int.tryParse('${j['tien_do_sau_cap_nhat'] ?? 0}') ?? 0,
        isDeleted: j['is_deleted'] == true || j['is_deleted'] == 1,
      );

  Map<String, dynamic> toSupabaseMap() => {
        'id': id,
        'nhiem_vu_id': nhiemVuId,
        'ngay_cap_nhat': ngayCapNhat,
        'noi_dung_ket_qua': noiDungKetQua,
        'vuong_mac': vuongMac,
        'san_pham': sanPham,
        'tien_do_sau_cap_nhat': tienDoSauCapNhat,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'is_deleted': isDeleted,
      };
}

class DailyNoteItem {
  String id;
  String ngayGhi;
  String tieuDe;
  String loai;
  String noiDung;
  String? nhiemVuId;
  bool ghim;
  bool isDeleted;

  DailyNoteItem({
    required this.id,
    required this.ngayGhi,
    required this.tieuDe,
    this.loai = 'Nhật ký ngày',
    this.noiDung = '',
    this.nhiemVuId,
    this.ghim = false,
    this.isDeleted = false,
  });

  factory DailyNoteItem.fromJson(Map<String, dynamic> j) => DailyNoteItem(
        id: (j['id'] ?? '').toString(),
        ngayGhi: (j['ngay_ghi'] ?? todayIso()).toString(),
        tieuDe: (j['tieu_de'] ?? '').toString(),
        loai: (j['loai'] ?? 'Nhật ký ngày').toString(),
        noiDung: (j['noi_dung'] ?? '').toString(),
        nhiemVuId: j['nhiem_vu_id']?.toString(),
        ghim: j['ghim'] == true || j['ghim'] == 1,
        isDeleted: j['is_deleted'] == true || j['is_deleted'] == 1,
      );

  Map<String, dynamic> toSupabaseMap() => {
        'id': id,
        'ngay_ghi': ngayGhi,
        'tieu_de': tieuDe,
        'loai': loai,
        'noi_dung': noiDung,
        'nhiem_vu_id': (nhiemVuId == null || nhiemVuId!.isEmpty) ? null : nhiemVuId,
        'ghim': ghim,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'is_deleted': isDeleted,
      };
}

class ReviewAlertItem {
  final String bucket; // overdue | today | next_3
  final bool isSubtask;
  final TaskItem task;
  final SubtaskItem? subtask;
  final int daysDiff;

  ReviewAlertItem({
    required this.bucket,
    required this.isSubtask,
    required this.task,
    this.subtask,
    required this.daysDiff,
  });

  String get title => isSubtask ? (subtask?.tieuDe ?? '') : task.tenNhiemVu;
  String get deadline => isSubtask ? (subtask?.hanHoanThanh ?? '') : task.hanHoanThanh;
  String get priority => isSubtask ? (subtask?.mucUuTien ?? 'Trung bình') : task.mucUuTien;
  int get progress => isSubtask ? (subtask?.phanTramTienDo ?? 0) : task.phanTramTienDo;
}


class SavedRecordingItem {
  final String id;
  final String filePath;
  String title;
  final String createdAt;
  final int durationSeconds;
  final int fileSizeBytes;
  bool isProcessed;

  SavedRecordingItem({
    required this.id,
    required this.filePath,
    required this.title,
    required this.createdAt,
    required this.durationSeconds,
    required this.fileSizeBytes,
    this.isProcessed = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'title': title,
        'createdAt': createdAt,
        'durationSeconds': durationSeconds,
        'fileSizeBytes': fileSizeBytes,
        'isProcessed': isProcessed,
      };

  factory SavedRecordingItem.fromJson(Map<String, dynamic> j) => SavedRecordingItem(
        id: (j['id'] ?? '').toString(),
        filePath: (j['filePath'] ?? '').toString(),
        title: (j['title'] ?? 'Ghi âm').toString(),
        createdAt: (j['createdAt'] ?? '').toString(),
        durationSeconds: (j['durationSeconds'] is int)
            ? j['durationSeconds'] as int
            : int.tryParse('${j['durationSeconds'] ?? 0}') ?? 0,
        fileSizeBytes: (j['fileSizeBytes'] is int)
            ? j['fileSizeBytes'] as int
            : int.tryParse('${j['fileSizeBytes'] ?? 0}') ?? 0,
        isProcessed: j['isProcessed'] == true,
      );
}


const List<String> kScheduleTypes = [
  'Họp',
  'Công tác',
  'Tiếp khách',
  'Sự kiện',
];

const List<String> kScheduleStatuses = [
  'Sắp diễn ra',
  'Đã xong',
  'Hoãn/Hủy',
];

const List<int> kScheduleRemindOptions = [0, 5, 15, 30, 60];

bool matchesTimeFilter(
  String? isoDate, {
  required String mode, // 'all' | 'day' | 'month' | 'quarter' | 'year'
  String dayIso = '',
  int year = 2026,
  int month = 1,
  int quarter = 1,
}) {
  if (mode == 'all') return true;
  final s = (isoDate ?? '').trim();
  if (s.length < 10) return false;
  final y = int.tryParse(s.substring(0, 4));
  final mo = int.tryParse(s.substring(5, 7));
  if (y == null || mo == null) return false;
  switch (mode) {
    case 'day':
      return dayIso.isEmpty || s.substring(0, 10) == dayIso.substring(0, 10);
    case 'month':
      return y == year && mo == month;
    case 'quarter':
      final q = ((mo - 1) ~/ 3) + 1;
      return y == year && q == quarter;
    case 'year':
      return y == year;
    default:
      return true;
  }
}

class ScheduleItem {
  String id;
  String tieuDe;
  String loai;
  String ngay;
  String gioBatDau;
  String gioKetThuc;
  String diaDiem;
  String chuTri;
  String thanhPhan;
  String noiDungChuanBi;
  String? nhiemVuId;
  int nhacTruocPhut;
  String trangThai;
  bool isDeleted;

  ScheduleItem({
    required this.id,
    required this.tieuDe,
    this.loai = 'Họp',
    required this.ngay,
    this.gioBatDau = '08:30',
    this.gioKetThuc = '',
    this.diaDiem = '',
    this.chuTri = '',
    this.thanhPhan = '',
    this.noiDungChuanBi = '',
    this.nhiemVuId,
    this.nhacTruocPhut = 15,
    this.trangThai = 'Sắp diễn ra',
    this.isDeleted = false,
  });

  factory ScheduleItem.fromJson(Map<String, dynamic> j) => ScheduleItem(
        id: (j['id'] ?? '').toString(),
        tieuDe: (j['tieu_de'] ?? '').toString(),
        loai: (j['loai'] ?? 'Họp').toString(),
        ngay: (j['ngay'] ?? todayIso()).toString(),
        gioBatDau: (j['gio_bat_dau'] ?? '08:30').toString(),
        gioKetThuc: (j['gio_ket_thuc'] ?? '').toString(),
        diaDiem: (j['dia_diem'] ?? '').toString(),
        chuTri: (j['chu_tri'] ?? '').toString(),
        thanhPhan: (j['thanh_phan'] ?? '').toString(),
        noiDungChuanBi: (j['noi_dung_chuan_bi'] ?? '').toString(),
        nhiemVuId: j['nhiem_vu_id']?.toString(),
        nhacTruocPhut: (j['nhac_truoc_phut'] is int)
            ? j['nhac_truoc_phut'] as int
            : int.tryParse('${j['nhac_truoc_phut'] ?? 15}') ?? 15,
        trangThai: (j['trang_thai'] ?? 'Sắp diễn ra').toString(),
        isDeleted: j['is_deleted'] == true || j['is_deleted'] == 1,
      );

  Map<String, dynamic> toSupabaseMap() => {
        'id': id,
        'tieu_de': tieuDe,
        'loai': loai,
        'ngay': ngay,
        'gio_bat_dau': gioBatDau,
        'gio_ket_thuc': gioKetThuc,
        'dia_diem': diaDiem,
        'chu_tri': chuTri,
        'thanh_phan': thanhPhan,
        'noi_dung_chuan_bi': noiDungChuanBi,
        'nhiem_vu_id': (nhiemVuId == null || nhiemVuId!.isEmpty) ? null : nhiemVuId,
        'nhac_truoc_phut': nhacTruocPhut,
        'trang_thai': trangThai,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'is_deleted': isDeleted,
      };
}
