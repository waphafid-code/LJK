import 'package:flutter/material.dart';

import '../models/scan_result_model.dart';
import '../models/student_model.dart';

/// Modal bottom sheet for 1-tap selection from the 216 students with class filter & search.
class StudentPickerSheet extends StatefulWidget {
  const StudentPickerSheet({
    super.key,
    required this.students,
    required this.scanHistory,
    this.initialClass,
    this.selectedStudentId,
    this.requireClassFirst = false,
  });

  final List<Student> students;
  final Map<String, ScanResult> scanHistory;
  final String? initialClass;
  final String? selectedStudentId;

  /// When true (sheet class could not be read from the LJK), the teacher
  /// must pick a class first: no class is pre-selected — never a default
  /// class such as X E.1 — the student list stays empty until a class chip
  /// is tapped, and then only that class's 36 students are shown.
  final bool requireClassFirst;

  static Future<Student?> show(
    BuildContext context, {
    required List<Student> students,
    required Map<String, ScanResult> scanHistory,
    String? initialClass,
    String? selectedStudentId,
    bool requireClassFirst = false,
  }) {
    return showModalBottomSheet<Student>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StudentPickerSheet(
        students: students,
        scanHistory: scanHistory,
        initialClass: initialClass,
        selectedStudentId: selectedStudentId,
        requireClassFirst: requireClassFirst,
      ),
    );
  }

  @override
  State<StudentPickerSheet> createState() => _StudentPickerSheetState();
}

class _StudentPickerSheetState extends State<StudentPickerSheet> {
  final TextEditingController _searchController = TextEditingController();

  /// Selected class filter, or null when no class is chosen yet
  /// ([StudentPickerSheet.requireClassFirst] with an unreadable class).
  /// Never defaults to a class: an unknown class shows no students until
  /// the teacher picks one.
  String? _selectedClass;

  @override
  void initState() {
    super.initState();
    if (widget.requireClassFirst &&
        (widget.initialClass == null ||
            !kAllClasses.contains(widget.initialClass))) {
      _selectedClass = null;
    } else {
      _selectedClass =
          (widget.initialClass != null && kAllClasses.contains(widget.initialClass))
              ? widget.initialClass!
              : 'Semua';
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchController.text.trim().toUpperCase();
    final classUnchosen = _selectedClass == null;
    final filtered = classUnchosen
        ? const <Student>[]
        : widget.students.where((s) {
            if (_selectedClass != 'Semua' && s.kelas != _selectedClass) {
              return false;
            }
            if (query.isNotEmpty) {
              return s.nama.toUpperCase().contains(query) ||
                  s.noAbsen.toString() == query ||
                  s.kelas.toUpperCase().contains(query);
            }
            return true;
          }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Pilih Siswa (${filtered.length})',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Cari nama atau nomor absen...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {});
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                // Class-first mode hides 'Semua': the teacher must choose
                // one class, and then only that class's students are shown.
                children: (widget.requireClassFirst
                        ? kAllClasses
                        : ['Semua', ...kAllClasses])
                    .map((kelas) {
                  final selected = _selectedClass == kelas;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(kelas),
                      selected: selected,
                      onSelected: (_) => setState(() => _selectedClass = kelas),
                    ),
                  );
                }).toList(),
              ),
            ),
            if (classUnchosen) ...[
              const SizedBox(height: 10),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFD97706),
                      size: 20,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Kelas tidak teridentifikasi — pilih kelas dulu',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Divider(height: 16),
            Expanded(
              child: ListView.separated(
                controller: scrollController,
                itemCount: filtered.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (context, index) {
                  final student = filtered[index];
                  final existing = widget.scanHistory[student.id];
                  final isCurrent = student.id == widget.selectedStudentId;
                  return ListTile(
                    selected: isCurrent,
                    selectedTileColor: const Color(0xFFF1F5F9),
                    leading: CircleAvatar(
                      backgroundColor: isCurrent
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFE2E8F0),
                      foregroundColor: isCurrent
                          ? Colors.white
                          : const Color(0xFF0F172A),
                      child: Text(
                        '${student.noAbsen}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    title: Text(
                      student.nama,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(student.kelas),
                    trailing: existing != null
                        ? Chip(
                            label: Text(
                              'Sudah (${existing.totalBenar}/${existing.totalSoal})',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF047857),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            backgroundColor: const Color(0xFFECFDF5),
                            side: BorderSide.none,
                          )
                        : const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).pop(student),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
