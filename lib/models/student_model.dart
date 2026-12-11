/// Ordered list of all six X Fase E classes at SMAN 4 Padang.
const List<String> kAllClasses = <String>[
  'X E.1',
  'X E.2',
  'X E.3',
  'X E.4',
  'X E.5',
  'X E.6',
];

/// Represents a student loaded from `assets/daftar_siswa.json`.
class Student implements Comparable<Student> {
  const Student({
    required this.id,
    required this.kelas,
    required this.noAbsen,
    required this.nama,
  });

  final String id;
  final String kelas;
  final int noAbsen;
  final String nama;

  factory Student.fromJson(Map<String, dynamic> json) {
    return Student(
      id: json['id'] as String,
      kelas: json['kelas'] as String,
      noAbsen: (json['no_absen'] as num).toInt(),
      nama: json['nama'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'kelas': kelas,
      'no_absen': noAbsen,
      'nama': nama,
    };
  }

  /// Numeric class index (1..6) for deterministic sorting.
  int get classOrder {
    final idx = kAllClasses.indexOf(kelas);
    return idx >= 0 ? idx + 1 : 99;
  }

  @override
  int compareTo(Student other) {
    final classCmp = classOrder.compareTo(other.classOrder);
    if (classCmp != 0) return classCmp;
    final absenCmp = noAbsen.compareTo(other.noAbsen);
    if (absenCmp != 0) return absenCmp;
    return id.compareTo(other.id);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is Student &&
            other.id == id &&
            other.kelas == kelas &&
            other.noAbsen == noAbsen &&
            other.nama == nama);
  }

  @override
  int get hashCode => Object.hash(id, kelas, noAbsen, nama);

  @override
  String toString() => '$kelas #$noAbsen - $nama ($id)';
}
