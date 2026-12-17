enum Repeat {
  once('仅一次'),
  daily('每天'),
  weekly('每周'),
  monthly('每月'),
  work('工作日'),
  holiday('法定节假日');

  const Repeat(this.label);
  final String label;
  bool get needsCalendar => this == work || this == holiday;
}

// 国务院办公厅 2026、2027 年放假安排。法定日与连休、补班分别处理。
const _holidays = {
  2026: {101, 216, 217, 218, 219, 405, 501, 502, 619, 925, 1001, 1002, 1003},
  2027: {101, 205, 206, 207, 208, 405, 501, 502, 609, 915, 1001, 1002, 1003},
};
const _breaks = {
  2026: [
    (101, 103),
    (215, 223),
    (404, 406),
    (501, 505),
    (619, 621),
    (925, 927),
    (1001, 1007),
  ],
  2027: [
    (101, 103),
    (205, 213),
    (403, 405),
    (501, 505),
    (609, 609),
    (915, 915),
    (1001, 1007),
  ],
};
const _makeup = {
  2026: {104, 214, 228, 509, 920, 1010},
  2027: {131, 214, 508, 926, 1009},
};

bool calendarKnown(DateTime d) => _holidays.containsKey(d.year);

DateTime? nextTime(
  Repeat rule,
  DateTime start,
  DateTime from, [
  DateTime? end,
]) {
  final first = start.isAfter(from) ? start : from;
  var t = DateTime(
    first.year,
    first.month,
    first.day,
    start.hour,
    start.minute,
  );
  while (end == null || !t.isAfter(end)) {
    if (rule.needsCalendar && !calendarKnown(t)) return null;
    final md = t.month * 100 + t.day;
    final matches = switch (rule) {
      Repeat.once => t == start,
      Repeat.daily => true,
      Repeat.weekly => t.weekday == start.weekday,
      Repeat.monthly =>
        t.day == start.day ||
            (t.day < start.day &&
                t.day == DateTime(t.year, t.month + 1, 0).day),
      Repeat.holiday => _holidays[t.year]!.contains(md),
      Repeat.work =>
        _makeup[t.year]!.contains(md) ||
            (t.weekday <= 5 &&
                !_breaks[t.year]!.any((r) => md >= r.$1 && md <= r.$2)),
    };
    if (matches && !t.isBefore(first)) return t;
    if (rule == Repeat.once) return null;
    t = DateTime(t.year, t.month, t.day + 1, start.hour, start.minute);
  }
  return null;
}
