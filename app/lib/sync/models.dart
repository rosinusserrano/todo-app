// Row models shared by the local database and the sync protocol.
//
// Every model carries the three sync columns described in server/db.js:
// a client-generated `uuid`, an `updatedAt` used for last-write-wins conflict
// resolution, and a `deletedAt` tombstone. Nothing is ever hard-deleted, so a
// peer can always tell "removed" from "not yet seen".

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../task_variables.dart';

const _uuid = Uuid();

String newId() => _uuid.v4();

/// Timestamps are RFC 3339 **with an offset**, matching what the Rust backend
/// wrote (`chrono::Local::now().to_rfc3339()`), so existing rows migrate
/// without reformatting.
///
/// The offset has to be written explicitly, because Dart will not do it:
/// `DateTime.now().toIso8601String()` appends `Z` for a UTC value and
/// **nothing at all** for a local one, so it produced a naive wall-clock
/// reading - `2026-08-14T10:40:25.991547` - that says nothing about which
/// clock read it. That is not an instant, and last-write-wins needs an
/// instant: a phone in New York editing a row at 09:30 (13:30 UTC) wrote a
/// stamp that sorts *below* a desktop in Madrid that had edited it half an
/// hour earlier at 15:00 (13:00 UTC), so the older edit won and the newer one
/// was silently dropped. [compareStamps] was already written to parse rather
/// than compare as text for exactly this reason - it just had no offset to
/// read.
///
/// The wall-clock part is unchanged, which is what makes this safe to start
/// doing to a database full of the old naive stamps: anything still comparing
/// these as strings (the server's merge did until it learned to parse them)
/// orders a new stamp against an old one exactly as it did before, while
/// everything that parses now gets the real instant.
String nowStamp() => stampOf(DateTime.now());

/// [nowStamp] for an arbitrary time. Local reading plus the offset that was in
/// force *at that time*, so a stamp written either side of a DST change
/// carries its own offset rather than today's.
String stampOf(DateTime at) {
  final local = at.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final abs = offset.abs();
  final hh = abs.inHours.toString().padLeft(2, '0');
  final mm = (abs.inMinutes % 60).toString().padLeft(2, '0');
  return '${local.toIso8601String()}$sign$hh:$mm';
}

/// Reminders and calendar events are stored as an instant, in UTC, unlike the
/// local-time stamps above. Both are a moment ("in an hour", or the instant
/// 18:00 resolved to on the device that set it), so the instant is the part
/// that has to survive travelling to another timezone - the wall-clock reading
/// is not.
///
/// Truncated to milliseconds, which is what makes these safe to compare **as
/// strings** in SQL - the way [LocalStore.eventsBetween] does. `toIso8601String`
/// prints three fractional digits when the microseconds are zero and six when
/// they are not, and "…00.000Z" sorts *after* "…00.000500Z" because 'Z' is
/// greater than '1'. Every instant printed at the same precision removes that
/// entirely.
String reminderStamp(DateTime at) {
  final utc = at.toUtc();
  final ms = DateTime.fromMillisecondsSinceEpoch(
    utc.millisecondsSinceEpoch,
    isUtc: true,
  );
  return ms.toIso8601String();
}

/// String comparison is a valid ordering for RFC 3339 only when the offsets
/// match, which is not guaranteed once a phone crosses a timezone. Parsing and
/// comparing as instants is correct everywhere.
int compareStamps(String a, String b) {
  final pa = DateTime.tryParse(a);
  final pb = DateTime.tryParse(b);
  if (pa == null || pb == null) return a.compareTo(b);
  return pa.toUtc().compareTo(pb.toUtc());
}

/// How a task repeats.
///
/// A small vocabulary rather than an RRULE: this is a todo widget, and "every
/// second Tuesday except in August" is a calendar's problem. The rule carries
/// the *period* only - the time of day is [Task.remindAt]'s, so there is one
/// place a recurring reminder's clock is stored and it is the same place a
/// one-off's is.
///
/// Five of them are plain words ([rules]) and are what a **calendar block** may
/// carry. Three more are parsed, and are for tasks only:
///
///   `month-last`          the last day of every month
///   `month-<ord>-<wd>`    the first..fourth or last weekday of every month,
///                         e.g. `month-1-mon`
///   `every-<n>-<unit>`    every n days / weeks / months / years, e.g.
///                         `every-2-w`
///
/// The first two exist because a due date cannot stand for them. "Monthly" is
/// already "the same day of the month as the reminder", so the 31st and the 8th
/// need no rule of their own - but the **last** day of the month is a different
/// date every month, and so is the first Monday, and a monthly rule walked from
/// the 31st clamps to 28 February and then stays there. See [nth], which is the
/// same trap one level up.
///
/// The parsed forms are deliberately **not** in [rules], and [nth] does not
/// expand them: a calendar block's occurrences come from `nth`, and nothing can
/// give a block one of these rules. An unknown rule already means "no further
/// occurrences", which is also the right answer for a rule this build does not
/// know - a newer device's, arrived by sync.
class Recur {
  static const daily = 'daily';
  static const weekdays = 'weekdays';
  static const weekly = 'weekly';
  static const monthly = 'monthly';
  static const yearly = 'yearly';

  /// The plain-word rules, and the only ones a calendar event may carry.
  static const rules = [daily, weekdays, weekly, monthly, yearly];

  static const labels = {
    daily: 'Every day',
    weekdays: 'Every weekday',
    weekly: 'Every week',
    monthly: 'Every month',
    yearly: 'Every year',
  };

  /// The last day of every month. A rule of its own because no due date can
  /// stand for it - [monthly] from the 31st becomes the 28th in February and,
  /// walking from there, stays the 28th.
  static const monthLast = 'month-last';

  /// `every-<n>-<unit>`; unit is one of [unitDay], [unitWeek], [unitMonth],
  /// [unitYear]. The interval form - "every two weeks" - and the one whose
  /// meaning depends on [Task.recurFrom].
  static String every(int n, String unit) => 'every-$n-$unit';

  /// `month-<ord>-<weekday>`, e.g. `month-1-mon`. [ord] is 1-4 or [ordLast],
  /// and [weekday] is a [DateTime] weekday.
  static String nthWeekday(int ord, int weekday) =>
      'month-${ord == ordLast ? 'last' : ord}-${_weekdayNames[weekday - 1]}';

  static const unitDay = 'd';
  static const unitWeek = 'w';
  static const unitMonth = 'm';
  static const unitYear = 'y';
  static const units = [unitDay, unitWeek, unitMonth, unitYear];

  /// "the last one in the month", wherever an ordinal is expected. -1 rather
  /// than 5, because a month with five Mondays and a month with four both have
  /// exactly one last Monday.
  static const ordLast = -1;
  static const ordinals = [1, 2, 3, 4, ordLast];

  static const _weekdayNames = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  static const _weekdayLabels = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  static const _ordinalLabels = {
    1: 'First',
    2: 'Second',
    3: 'Third',
    4: 'Fourth',
    ordLast: 'Last',
  };
  static const _unitLabels = {
    unitDay: ['day', 'days'],
    unitWeek: ['week', 'weeks'],
    unitMonth: ['month', 'months'],
    unitYear: ['year', 'years'],
  };

  static String label(String rule) {
    final plain = labels[rule];
    if (plain != null) return plain;
    if (rule == monthLast) return 'Last day of the month';

    final interval = _interval(rule);
    if (interval != null) {
      final (n, unit) = interval;
      final words = _unitLabels[unit]!;
      return n == 1 ? 'Every ${words[0]}' : 'Every $n ${words[1]}';
    }

    final nthWd = _nthWeekday(rule);
    if (nthWd != null) {
      final (ord, weekday) = nthWd;
      return '${_ordinalLabels[ord]} ${_weekdayLabels[weekday - 1]} of the month';
    }
    // A rule this build does not know. Printing it raw is honest, and is what
    // this did before the vocabulary grew.
    return rule;
  }

  /// Whether [next] can do anything with this rule at all.
  static bool isKnown(String rule) =>
      rules.contains(rule) ||
      rule == monthLast ||
      _interval(rule) != null ||
      _nthWeekday(rule) != null;

  /// `every-<n>-<unit>` decomposed, or null.
  static (int, String)? _interval(String rule) {
    final parts = rule.split('-');
    if (parts.length != 3 || parts[0] != 'every') return null;
    final n = int.tryParse(parts[1]);
    if (n == null || n < 1 || !units.contains(parts[2])) return null;
    return (n, parts[2]);
  }

  /// `month-<ord>-<weekday>` decomposed as (ordinal, DateTime weekday), or
  /// null. [monthLast] is a different rule and is not matched here.
  static (int, int)? _nthWeekday(String rule) {
    final parts = rule.split('-');
    if (parts.length != 3 || parts[0] != 'month') return null;
    final ord = parts[1] == 'last' ? ordLast : int.tryParse(parts[1]);
    if (ord == null || (ord != ordLast && (ord < 1 || ord > 4))) return null;
    final wd = _weekdayNames.indexOf(parts[2]);
    if (wd < 0) return null;
    return (ord, wd + 1);
  }

  /// The [ord]-th [weekday] of the given month, at [at]'s time of day, or null
  /// when that month has no such day. Every month has at least four of every
  /// weekday, so for the ordinals this vocabulary allows null never happens -
  /// it is there so a malformed rule fails quietly rather than inventing a day.
  static DateTime? _weekdayOfMonth(
    int year,
    int month,
    int ord,
    int weekday,
    DateTime at,
  ) {
    DateTime on(int day) =>
        DateTime(year, month, day, at.hour, at.minute, at.second);
    final lastDay = DateTime(year, month + 1, 0).day;

    if (ord == ordLast) {
      for (var day = lastDay; day > lastDay - 7; day--) {
        if (on(day).weekday == weekday) return on(day);
      }
      return null;
    }

    for (var day = 1; day <= 7; day++) {
      if (on(day).weekday != weekday) continue;
      final target = day + 7 * (ord - 1);
      return target <= lastDay ? on(target) : null;
    }
    return null;
  }

  /// The occurrence after [from] under [rule], or null if the rule is unknown.
  ///
  /// **Calendar arithmetic, not duration arithmetic, and in local time.** A
  /// reminder is set at a wall-clock time - "every day at 09:00" - and adding
  /// `Duration(days: 1)` to an instant shifts that reading by an hour across a
  /// DST boundary, so a daily 09:00 alarm would drift to 08:00 for half the
  /// year. Building the next DateTime from its parts keeps the reading and lets
  /// Dart normalise the overflow (month 13 becomes January).
  ///
  /// Day-of-month overflow clamps the same way: `DateTime(2026, 2, 31)`
  /// normalises to 3 March, which is not what "monthly" means to anyone with a
  /// task on the 31st, so [monthly] pulls it back to the last day of the target
  /// month instead.
  static DateTime? next(DateTime from, String rule) {
    final l = from.toLocal();
    DateTime at(int year, int month, int day) =>
        DateTime(year, month, day, l.hour, l.minute, l.second);

    switch (rule) {
      case daily:
        return at(l.year, l.month, l.day + 1);

      case weekdays:
        // Friday, Saturday and Sunday all land on the following Monday.
        var d = at(l.year, l.month, l.day + 1);
        while (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
          d = at(d.year, d.month, d.day + 1);
        }
        return d;

      case weekly:
        return at(l.year, l.month, l.day + 7);

      case monthly:
        final lastDay = DateTime(l.year, l.month + 2, 0).day;
        return at(l.year, l.month + 1, l.day > lastDay ? lastDay : l.day);

      case yearly:
        // 29 February in a common year becomes the 28th, for the same reason.
        final lastDay = DateTime(l.year + 1, l.month + 1, 0).day;
        return at(l.year + 1, l.month, l.day > lastDay ? lastDay : l.day);
    }

    // The last day of every month. Asked as "the first month-end strictly after
    // this instant", which is what makes a rule set from mid-month land on the
    // end of *this* month rather than skipping one.
    if (rule == monthLast) {
      for (var ahead = 0; ahead < 3; ahead++) {
        final end = DateTime(l.year, l.month + ahead + 1, 0);
        final candidate = at(end.year, end.month, end.day);
        if (candidate.isAfter(l)) return candidate;
      }
      return null;
    }

    final nthWd = _nthWeekday(rule);
    if (nthWd != null) {
      final (ord, weekday) = nthWd;
      // Same question, and the same reason for asking it that way: a rule set
      // on the 2nd means the first Monday of this month if that is still to
      // come. Three months is plenty - every month has one.
      for (var ahead = 0; ahead < 3; ahead++) {
        final month = DateTime(l.year, l.month + ahead);
        final candidate =
            _weekdayOfMonth(month.year, month.month, ord, weekday, l);
        if (candidate != null && candidate.isAfter(l)) return candidate;
      }
      return null;
    }

    final interval = _interval(rule);
    if (interval != null) {
      final (n, unit) = interval;
      switch (unit) {
        case unitDay:
          return at(l.year, l.month, l.day + n);
        case unitWeek:
          return at(l.year, l.month, l.day + 7 * n);
        case unitMonth:
          final lastDay = DateTime(l.year, l.month + n + 1, 0).day;
          return at(l.year, l.month + n, l.day > lastDay ? lastDay : l.day);
        case unitYear:
          final lastDay = DateTime(l.year + n, l.month + 1, 0).day;
          return at(l.year + n, l.month, l.day > lastDay ? lastDay : l.day);
      }
    }

    return null;
  }

  /// The occurrence [n] steps after [anchor], counted **from the anchor** and
  /// not from the one before it.
  ///
  /// That distinction is the whole reason this exists beside [next]. Clamping
  /// is per step, so walking a monthly rule from 31 January lands on 28
  /// February and then, because the walk continues from *there*, on 28 March
  /// and the 28th of every month after it: one short February silently rewrites
  /// the rule. Measuring each occurrence from the anchor gives 31 January,
  /// 28 February, 31 March, which is what "monthly on the 31st" means and what
  /// every other calendar draws.
  ///
  /// [Task.nextOccurrence] goes on using [next], and should: a task spawns its
  /// successor when the current one is completed, so there is no anchor left to
  /// count from - the row in front of you *is* the series.
  static DateTime? nth(DateTime anchor, String rule, int n) {
    final a = anchor.toLocal();
    DateTime at(int year, int month, int day) =>
        DateTime(year, month, day, a.hour, a.minute, a.second);

    /// The last day of the month [month] of [year] falls in, after Dart has
    /// normalised any overflow (month 13 is January of the next year).
    int lastDayOf(int year, int month) => DateTime(year, month + 1, 0).day;

    switch (rule) {
      case daily:
        return at(a.year, a.month, a.day + n);

      case weekly:
        return at(a.year, a.month, a.day + 7 * n);

      case weekdays:
        // Anchor on a weekend means the series starts on the Monday; from
        // there it is five occurrences per seven days, exactly.
        var first = a;
        while (first.weekday == DateTime.saturday ||
            first.weekday == DateTime.sunday) {
          first = at(first.year, first.month, first.day + 1);
        }
        final w = first.weekday - DateTime.monday; // 0..4
        final idx = w + n;
        final days = (idx ~/ 5) * 7 + (idx % 5) - w;
        return at(first.year, first.month, first.day + days);

      case monthly:
        final month = a.month + n;
        final year = a.year + (month - 1) ~/ 12;
        final normalised = (month - 1) % 12 + 1;
        final last = lastDayOf(year, normalised);
        return at(year, normalised, a.day > last ? last : a.day);

      case yearly:
        final year = a.year + n;
        final last = lastDayOf(year, a.month);
        return at(year, a.month, a.day > last ? last : a.day);
    }
    return null;
  }

  /// Namespace for [Task.nextOccurrence]'s derived uuids. A fixed constant, so
  /// two devices deriving the same occurrence agree.
  static const occurrenceNamespace = '6f9a1c2e-4d3b-5a7f-8e10-2b6c4d9f1a35';
}

/// Which instant a repeat is measured from. See [Task.recurFrom].
///
/// A two-value vocabulary in a text column rather than a boolean, for the
/// reason [Task.priority] is an integer: a third answer is a plausible request
/// ("from when it was *started*"), and answering it with a second boolean would
/// leave two flags that can disagree after a merge.
class RecurFrom {
  /// From the due date this occurrence carried. The calendar keeps its rhythm
  /// whatever you do about it, which is what a monthly report needs.
  static const schedule = 'schedule';

  /// From when it was actually ticked. What "every two weeks after I last did
  /// it" means, and the only reading under which being late does not turn a
  /// fortnightly job into a queue of overdue ones.
  static const completion = 'completion';

  static const all = [schedule, completion];

  static const labels = {
    schedule: 'On a schedule',
    completion: 'After it is done',
  };
}

abstract class SyncRow {
  String get uuid;
  String get updatedAt;
  String? get deletedAt;

  bool get isDeleted => deletedAt != null;

  Map<String, Object?> toMap();
}

class Workspace implements SyncRow {
  @override
  final String uuid;
  final String name;
  final String color;
  final int sortOrder;

  /// Other names for it in a task's title - `#MT` for "Master thesis" -
  /// stored without the `#`. Empty for most workspaces; null in the
  /// database (v19), which is what every older row means.
  final List<String> shortcuts;

  /// The workspace this one is a **project** of, or null for a workspace
  /// (v21). A project is a whole workspace - list, notes, shelves,
  /// collections, history - drawn as one row in its parent's list, and
  /// [sortOrder] is then its place *among that list's tasks*. One level
  /// only: a project's own parent is never a project.
  final String? parentUuid;

  /// When the project was put away, or null while it is on its parent's list.
  /// Archived is frozen as it was, open tasks and all; nothing in it reminds,
  /// spawns or turns up in a session until it is restored.
  final String? archivedAt;

  /// Automatic overdue (v25): a task open this many days with nothing saying
  /// when it will be done counts as overdue (see [Task.isStale]). Null is
  /// off, which is what every older row means. Set on a workspace only; its
  /// projects follow it, as they do its colour.
  final int? staleDays;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const Workspace({
    required this.uuid,
    required this.name,
    required this.color,
    required this.sortOrder,
    this.shortcuts = const [],
    this.parentUuid,
    this.archivedAt,
    this.staleDays,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  bool get isProject => parentUuid != null;
  bool get isArchived => archivedAt != null;

  Workspace copyWith({
    String? name,
    String? color,
    int? sortOrder,
    List<String>? shortcuts,
    String? archivedAt,
    bool clearArchived = false,
    int? staleDays,
    bool clearStale = false,
    String? updatedAt,
    String? deletedAt,
    bool clearDeleted = false,
  }) =>
      Workspace(
        uuid: uuid,
        name: name ?? this.name,
        color: color ?? this.color,
        sortOrder: sortOrder ?? this.sortOrder,
        shortcuts: shortcuts ?? this.shortcuts,
        parentUuid: parentUuid,
        archivedAt: clearArchived ? null : (archivedAt ?? this.archivedAt),
        staleDays: clearStale ? null : (staleDays ?? this.staleDays),
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'name': name,
        'color': color,
        'sort_order': sortOrder,
        'shortcuts': shortcuts.isEmpty ? null : jsonEncode(shortcuts),
        'parent_uuid': parentUuid,
        'archived_at': archivedAt,
        'stale_days': staleDays,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static Workspace fromMap(Map<String, Object?> m) => Workspace(
        uuid: m['uuid']! as String,
        name: m['name']! as String,
        color: m['color']! as String,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        shortcuts: _decodeShortcuts(m['shortcuts']),
        parentUuid: m['parent_uuid'] as String?,
        archivedAt: m['archived_at'] as String?,
        staleDays: _positive(m['stale_days']),
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );

  /// A day count, or off: zero, negative or not a number all read as off.
  static int? _positive(Object? raw) {
    final n = (raw as num?)?.toInt();
    return n == null || n <= 0 ? null : n;
  }

  /// A list of strings, or nothing: a value another build wrote that is not
  /// one reads as no shortcuts rather than failing the whole load.
  static List<String> _decodeShortcuts(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final v = jsonDecode(raw);
      if (v is List) return List.unmodifiable(v.whereType<String>());
    } on FormatException {
      // Fall through.
    }
    return const [];
  }
}

/// A titled shelf of tasks inside one workspace - "Backlog", "Future ideas".
///
/// The point of a parked group is that it is *not* your current list, so
/// nothing in it competes with the tasks you actually mean to do today. What
/// stops that from becoming a place things go to die is [reviewEveryDays]: the
/// group goes overdue on its own schedule and says so, and clearing that is a
/// deliberate act rather than something time does for you.
class ParkedGroup implements SyncRow {
  @override
  final String uuid;
  final String workspaceUuid;
  final String title;

  /// How often the group asks to be looked at. Monthly by default.
  final int reviewEveryDays;

  /// When it was last reviewed, or null if never - in which case the clock runs
  /// from [createdAt] instead, so a group made today is not instantly overdue.
  final String? lastReviewedAt;

  final int sortOrder;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  static const defaultReviewEveryDays = 30;

  const ParkedGroup({
    required this.uuid,
    required this.workspaceUuid,
    required this.title,
    this.reviewEveryDays = defaultReviewEveryDays,
    this.lastReviewedAt,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  /// When the next review falls due. Parsed as instants for the same reason
  /// [compareStamps] exists - the stamps can come from another timezone.
  DateTime? get reviewDueAt {
    final from = DateTime.tryParse(lastReviewedAt ?? createdAt);
    if (from == null || reviewEveryDays <= 0) return null;
    return from.toLocal().add(Duration(days: reviewEveryDays));
  }

  /// The hour a review reminder goes off.
  static const reviewHour = 9;

  /// When to be reminded of the review: the first [reviewHour] at or after
  /// it falls due. A morning nudge, rather than whatever hour of the night
  /// the shelf was last looked at (Marco, 2026-10-21).
  DateTime? get reviewRemindAt {
    final due = reviewDueAt;
    if (due == null) return null;
    final same = DateTime(due.year, due.month, due.day, reviewHour);
    return same.isBefore(due)
        ? DateTime(due.year, due.month, due.day + 1, reviewHour)
        : same;
  }

  bool isReviewDue([DateTime? now]) {
    final at = reviewDueAt;
    if (at == null) return false;
    return !at.isAfter(now ?? DateTime.now());
  }

  ParkedGroup copyWith({
    String? title,
    int? reviewEveryDays,
    String? lastReviewedAt,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
    bool clearDeleted = false,
  }) =>
      ParkedGroup(
        uuid: uuid,
        workspaceUuid: workspaceUuid,
        title: title ?? this.title,
        reviewEveryDays: reviewEveryDays ?? this.reviewEveryDays,
        lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'workspace_uuid': workspaceUuid,
        'title': title,
        'review_every_days': reviewEveryDays,
        'last_reviewed_at': lastReviewedAt,
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static ParkedGroup fromMap(Map<String, Object?> m) => ParkedGroup(
        uuid: m['uuid']! as String,
        workspaceUuid: m['workspace_uuid']! as String,
        title: m['title']! as String,
        reviewEveryDays: (m['review_every_days'] as num?)?.toInt() ??
            defaultReviewEveryDays,
        lastReviewedAt: m['last_reviewed_at'] as String?,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

class Task implements SyncRow {
  @override
  final String uuid;
  final String workspaceUuid;
  final String text;
  final String createdAt;

  /// Null means active; set means completed, and the value is when it was
  /// checked off. This is the same state flag the Rust backend used, kept so
  /// history survives the migration.
  final String? completedAt;
  final int sortOrder;

  /// Focus mode. Globally exclusive - see the normalization in server/db.js
  /// for why that invariant needs enforcing after a merge.
  final bool inProgress;

  /// When this task should nag, or null for no reminder. Syncs like any other
  /// field, so setting a reminder on the phone arms it on the desktop too.
  ///
  /// Whether it has *already* fired is deliberately not stored here: that is a
  /// per-device fact, and syncing it would mean the first device to remind you
  /// silences all the others.
  final String? remindAt;

  /// How this task repeats, or null for a one-off. One of [Recur.rules].
  ///
  /// The rule is the *period* only - the time of day comes from [remindAt],
  /// which keeps its exact meaning of "the next time this nags". That is what
  /// makes recurrence cheap: ReminderService, describeReminder, the overdue
  /// styling and NotificationService all go on reading one instant and needed
  /// no changes for this.
  ///
  /// Completing a recurring task spawns the next occurrence as a *new row*
  /// rather than re-arming this one - see [nextOccurrence]. An occurrence is a
  /// todo in its own right, so the completed row lands in History by having a
  /// `completed_at` like any other, and History needed no changes either.
  /// Re-arming and logging completions separately would mean a second table
  /// and two answers to "what did I finish".
  final String? recur;

  /// Which instant the next occurrence is measured from: [RecurFrom.schedule]
  /// (the due date this one carried) or [RecurFrom.completion] (when it was
  /// actually ticked).
  ///
  /// The whole of the second kind of repeat. "Clean the kitchen every two
  /// weeks" made on 1 January and done on the 8th is due again on the 22nd, not
  /// on the 15th - the interval is between *doings*, and measuring it from the
  /// schedule turns a fortnightly job into a backlog of overdue ones the first
  /// time you are late.
  ///
  /// Non-null *here*, and nullable in both databases. A row that arrives from a
  /// server without the column - written by a device on an older build - is
  /// read as [RecurFrom.schedule], which is what it means; keeping the model's
  /// field non-null is what stops there being a third "unset" state to reason
  /// about, and is why `copyWith` needs no clear flag for it.
  final String recurFrom;

  /// How long before its due time an occurrence is **created**, in minutes, or
  /// null for "as soon as the last one is ticked".
  ///
  /// Three states in one column rather than a flag plus a value, for the same
  /// reason [CalendarEvent.notifyMinutes] is one column: two can disagree after
  /// a merge. What they mean:
  ///
  ///   - **null** - the successor is written when this one is completed, which
  ///     is what recurrence did before this column existed and what every
  ///     pre-v15 row means. A task on this setting can never pile up: there is
  ///     at most one open occurrence, because making the next one requires
  ///     finishing this one.
  ///   - **0** - written when it falls due, ticked or not. This is the rule
  ///     half of "create the todo according to the rule at the specified
  ///     times": a monthly report appears on the last day of every month
  ///     whether or not last month's was ever sent, and an unanswered month is
  ///     a row that stays on the list saying so.
  ///   - **n** - written n minutes early, with the due date still the rule's.
  ///     "Three days before the end of the month" is this.
  ///
  /// Note it is *not* a second reminder: [remindAt] goes on being the one
  /// instant anything nags at.
  final int? recurLead;

  /// [text] before its `$(...)` variables were expanded, or null when the text
  /// is its own template - which is every task that uses no variables, and
  /// every row written before v15.
  ///
  /// The reason this exists at all: expansion happens once, when the row is
  /// written, against that occurrence's own due date. Without somewhere to keep
  /// the unexpanded form the first expansion would eat the variable and every
  /// occurrence after it would repeat one month's wording. Keeping the expanded
  /// text in [text] is what makes History a record of what was done rather than
  /// a template that re-renders itself every time it is drawn.
  final String? recurText;

  /// [notes] before expansion. Same rule as [recurText].
  final String? recurNotes;

  /// The [ParkedGroup] this task is shelved in, or null for a task on the
  /// current list. One nullable column rather than a second table: a parked
  /// task is the same row with the same history, just not on today's list, and
  /// splitting it in two would mean moving rows back and forth - losing the
  /// uuid, and with it the reminder and everything sync knows about it.
  final String? groupUuid;

  /// The [CalendarEvent] this task is planned into, or null for one that is not
  /// tied to a block of time.
  ///
  /// One nullable column for the same reason [groupUuid] is one: a planned task
  /// is the same row, with the same history, reminder and uuid - it has simply
  /// been said *when*. The cost is that a task belongs to at most one block,
  /// which a join table would not impose; that is the right trade here, because
  /// "do this twice" is two tasks, and a second table would have to be created,
  /// migrated, synced and garbage-collected to express it.
  ///
  /// Unlike parking, this does **not** take the task off the list: it is still
  /// something to do today, and hiding it until its block came round would make
  /// planning a week a way to lose things.
  final String? eventUuid;

  /// The long form: everything that did not fit on the line. Empty for the vast
  /// majority of tasks, which is why it is a column on the row rather than a
  /// table of its own - a nullable-by-convention text field costs an empty
  /// string per task, where a second table would cost a join, a migration, a
  /// sync entry and a garbage-collection rule.
  final String notes;

  /// How loudly this one is asking. `0` is an ordinary task and
  /// [priorityHigh] is a flagged one.
  ///
  /// An integer rather than a boolean because "urgent above high" is the
  /// obvious next request, and answering it with a second column would leave
  /// two flags that can disagree after a merge. The UI offers two values; the
  /// column can carry more without another migration.
  final int priority;

  /// A voice note: the SHA-256 of its bytes, or null for none. Set when a
  /// thought recorded aloud becomes a task, so what was said comes with it.
  /// The bytes are not in the row - see [VoiceNote] and `server/blobs.js`.
  final String? audio;

  /// How long [audio] runs, for the label before it is played.
  final int? audioMs;

  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  /// The one flagged level the UI currently sets.
  static const priorityHigh = 1;

  /// How many missed occurrences one sweep will lay down for a single series.
  ///
  /// A device that was off for a year with a daily rule has 365 occurrences
  /// nobody was ever going to do, and a list of 365 of them is not a catch-up,
  /// it is a mess to clear before the app is usable again. The most recent few
  /// are the ones that still mean anything.
  static const maxCatchUp = 8;

  /// How far forward [dueOccurrences] will walk while looking for the ones that
  /// are still owed. Pure arithmetic and no database, so this is cheap; the
  /// bound exists so a malformed rule cannot spin.
  static const _maxWalk = 800;

  const Task({
    required this.uuid,
    required this.workspaceUuid,
    required this.text,
    required this.createdAt,
    this.completedAt,
    this.sortOrder = 0,
    this.inProgress = false,
    this.remindAt,
    this.recur,
    this.recurFrom = RecurFrom.schedule,
    this.recurLead,
    this.recurText,
    this.recurNotes,
    this.groupUuid,
    this.eventUuid,
    this.notes = '',
    this.priority = 0,
    this.audio,
    this.audioMs,
    required this.updatedAt,
    this.deletedAt,
  });

  bool get isActive => completedAt == null && deletedAt == null;

  /// The voice note, or null.
  VoiceNote? get voice => audio == null ? null : VoiceNote(audio!, audioMs);

  bool get isPlanned => eventUuid != null;

  bool get hasNotes => notes.trim().isNotEmpty;

  bool get isHighPriority => priority >= priorityHigh;

  /// Local time, for display. The stored value is UTC - see [reminderStamp].
  DateTime? get remindAtTime {
    final parsed = remindAt == null ? null : DateTime.tryParse(remindAt!);
    return parsed?.toLocal();
  }

  /// Armed and in the past, on a task still worth nagging about. The row keeps
  /// showing this until the reminder is cleared or the task is checked off -
  /// the alert is a state, not just the instant it fired.
  bool isDue([DateTime? now]) {
    final at = remindAtTime;
    if (at == null || !isActive) return false;
    return !at.isAfter(now ?? DateTime.now());
  }

  /// When it was written, local time; null for a stamp that does not parse.
  DateTime? get createdAtTime => DateTime.tryParse(createdAt)?.toLocal();

  /// Automatic overdue: open on a list for [days] or more (the workspace's
  /// [Workspace.staleDays]) with nothing saying when it will be done - no
  /// reminder still ahead. A reminder later on is how a task is kept without
  /// the nag, which is the point: either it gets a date, a shelf, or done.
  /// Parked tasks are never stale; a shelf is where "not now" goes.
  bool isStale(int? days, [DateTime? now]) {
    if (days == null || days <= 0 || !isActive || groupUuid != null) {
      return false;
    }
    final t = now ?? DateTime.now();
    final at = remindAtTime;
    if (at != null && at.isAfter(t)) return false;
    final created = createdAtTime;
    if (created == null) return false;
    return !created.add(Duration(days: days)).isAfter(t);
  }

  @override
  bool get isDeleted => deletedAt != null;

  /// The occurrence that follows this one, or null when this task does not
  /// recur, has no reminder to count from, or carries a rule this build does
  /// not know (a newer device's, arrived by sync).
  ///
  /// **The uuid is derived, never generated.** Spawning happens on completion,
  /// completion is a write, and a write syncs - so two devices that both see
  /// the same task completed will both spawn its successor. With a generated
  /// id those are two rows that sync can only keep as siblings, which is how
  /// one account collected seven "Tasks" workspaces; derived from the parent
  /// and the occurrence instant, both devices produce the same row and the
  /// second spawn merges into the first. Same rule as [Calendar.forWorkspace]
  /// and [LocalStore.defaultWorkspaceUuid].
  ///
  /// Only the uuid has to agree. `created_at` and `updated_at` are each
  /// device's own clock, and last-write-wins settles them.
  ///
  /// The next occurrence is deliberately **not** planned into this one's block
  /// ([eventUuid] is dropped): a block of time is a specific moment, so
  /// inheriting it would plan next week's task into last week's afternoon.
  Task? nextOccurrence() {
    final rule = recur;
    final due = nextDueAt();
    if (rule == null || due == null) return null;

    // The reminder is the *schedule*, so an occurrence only carries one if this
    // one did. A "clean the kitchen every fortnight" with no reminder is a task
    // that comes back onto the list, not one that raises the window.
    final stamp = reminderStamp(due);
    final now = nowStamp();
    final title = recurText ?? text;
    final body = recurNotes ?? notes;

    return Task(
      // Derived from the parent and the occurrence instant, which is what makes
      // spawning idempotent: the sweep, the completion path and the other
      // device all produce the same row.
      uuid: _uuid.v5(Recur.occurrenceNamespace, '$uuid:$stamp'),
      workspaceUuid: workspaceUuid,
      text: expandTaskVariables(title, due),
      createdAt: now,
      sortOrder: sortOrder,
      remindAt: remindAt == null ? null : stamp,
      recur: rule,
      recurFrom: recurFrom,
      recurLead: recurLead,
      // The template travels; the expansion does not. See [recurText].
      recurText: recurText,
      recurNotes: recurNotes,
      // A recurring task parked in a group stays parked; that is a statement
      // about where it lives, not about this occurrence.
      groupUuid: groupUuid,
      notes: expandTaskVariables(body, due),
      priority: priority,
      updatedAt: now,
    );
  }

  /// When the occurrence after this one is **due**, or null when there will not
  /// be one.
  ///
  /// Two anchors, and the difference between them is the difference between the
  /// two kinds of repeat:
  ///
  ///   - [RecurFrom.schedule] counts from this occurrence's own due date, so
  ///     the series keeps the calendar's rhythm whatever you do about it.
  ///   - [RecurFrom.completion] counts from when it was ticked, at the same
  ///     time of day the reminder used - which is what "every two weeks after I
  ///     last did it" means, and it is null until it *has* been ticked.
  DateTime? nextDueAt() {
    final rule = recur;
    if (rule == null) return null;

    if (recurFrom == RecurFrom.completion) {
      final done = completedAt == null ? null : DateTime.tryParse(completedAt!);
      if (done == null) return null;
      return Recur.next(_atRemindTime(done.toLocal()), rule);
    }

    final from = remindAtTime;
    if (from == null) return null;
    return Recur.next(from, rule);
  }

  /// When the occurrence after this one should be **written**, or null when
  /// there will not be one.
  ///
  /// The lead is what separates "the next one appears when this one is done"
  /// from "the next one appears when it is due, done or not" - see [recurLead].
  DateTime? nextCreationAt() {
    final due = nextDueAt();
    if (due == null) return null;

    final lead = recurLead;
    if (lead == null) {
      // The legacy shape: the successor exists from the moment this one is
      // ticked. Counting from completion already implies a wait, so a missing
      // lead there is read as zero rather than as "immediately", which would
      // put the task back on the list the instant it left it.
      if (recurFrom == RecurFrom.completion) return due;
      final done = completedAt == null ? null : DateTime.tryParse(completedAt!);
      return done?.toLocal();
    }
    return due.subtract(Duration(minutes: lead));
  }

  /// [at]'s date with this task's reminder time of day, or [at] unchanged when
  /// there is no reminder. Keeps "every fortnight at 09:00" at 09:00 rather
  /// than at whatever minute the box happened to be ticked.
  DateTime _atRemindTime(DateTime at) {
    final clock = remindAtTime;
    if (clock == null) return at;
    return DateTime(at.year, at.month, at.day, clock.hour, clock.minute,
        clock.second);
  }

  /// Every occurrence after this one whose creation moment has already passed,
  /// oldest last-but-[maxCatchUp] dropped.
  ///
  /// Pure: it writes nothing and reads nothing, which is what lets the caller
  /// ask one batched question about which of these already exist rather than
  /// one question per candidate. Walking in memory is also why a device that
  /// was off for a year costs arithmetic rather than a thousand queries.
  ///
  /// The chain only continues where the successor can itself produce one - a
  /// schedule-anchored series, where each occurrence carries the due date the
  /// next is measured from. A completion-anchored one stops after the first,
  /// because the second is measured from a completion that has not happened.
  List<Task> dueOccurrences(DateTime now) {
    if (recur == null) return const [];

    final found = <Task>[];
    var parent = this;
    for (var i = 0; i < _maxWalk; i++) {
      final at = parent.nextCreationAt();
      if (at == null || at.isAfter(now)) break;
      final child = parent.nextOccurrence();
      if (child == null) break;
      found.add(child);
      parent = child;
    }

    if (found.length <= maxCatchUp) return found;
    return found.sublist(found.length - maxCatchUp);
  }

  Task copyWith({
    String? workspaceUuid,
    String? text,
    String? completedAt,
    int? sortOrder,
    bool? inProgress,
    String? remindAt,
    String? recur,
    String? recurFrom,
    int? recurLead,
    String? recurText,
    String? recurNotes,
    String? groupUuid,
    String? eventUuid,
    String? notes,
    int? priority,
    String? audio,
    int? audioMs,
    String? updatedAt,
    String? deletedAt,
    bool clearAudio = false,
    bool clearCompleted = false,
    bool clearDeleted = false,
    bool clearReminder = false,
    bool clearRecur = false,
    bool clearGroup = false,
    bool clearEvent = false,
    bool clearLead = false,
  }) =>
      Task(
        uuid: uuid,
        workspaceUuid: workspaceUuid ?? this.workspaceUuid,
        text: text ?? this.text,
        createdAt: createdAt,
        completedAt: clearCompleted ? null : (completedAt ?? this.completedAt),
        sortOrder: sortOrder ?? this.sortOrder,
        inProgress: inProgress ?? this.inProgress,
        remindAt: clearReminder ? null : (remindAt ?? this.remindAt),
        recur: clearRecur ? null : (recur ?? this.recur),
        // The three that describe the repeat go with it: a task that no longer
        // repeats has no anchor, no lead and no template, and leaving them set
        // would make "Once" a state that still remembers how to come back.
        recurFrom: clearRecur ? RecurFrom.schedule : (recurFrom ?? this.recurFrom),
        recurLead:
            clearRecur || clearLead ? null : (recurLead ?? this.recurLead),
        recurText: clearRecur ? null : (recurText ?? this.recurText),
        recurNotes: clearRecur ? null : (recurNotes ?? this.recurNotes),
        groupUuid: clearGroup ? null : (groupUuid ?? this.groupUuid),
        eventUuid: clearEvent ? null : (eventUuid ?? this.eventUuid),
        // No "clear" flag for these two: the empty string and 0 *are* the
        // cleared values, so passing them says it outright.
        notes: notes ?? this.notes,
        priority: priority ?? this.priority,
        audio: clearAudio ? null : (audio ?? this.audio),
        audioMs: clearAudio ? null : (audioMs ?? this.audioMs),
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'workspace_uuid': workspaceUuid,
        'text': text,
        'created_at': createdAt,
        'completed_at': completedAt,
        'sort_order': sortOrder,
        'in_progress': inProgress ? 1 : 0,
        'remind_at': remindAt,
        'recur': recur,
        'recur_from': recurFrom,
        'recur_lead': recurLead,
        'recur_text': recurText,
        'recur_notes': recurNotes,
        'group_uuid': groupUuid,
        'event_uuid': eventUuid,
        'notes': notes,
        'priority': priority,
        'audio': audio,
        'audio_ms': audioMs,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static Task fromMap(Map<String, Object?> m) => Task(
        uuid: m['uuid']! as String,
        workspaceUuid: m['workspace_uuid']! as String,
        text: m['text']! as String,
        createdAt: m['created_at']! as String,
        completedAt: m['completed_at'] as String?,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        inProgress: ((m['in_progress'] as num?)?.toInt() ?? 0) != 0,
        remindAt: m['remind_at'] as String?,
        recur: m['recur'] as String?,
        // Null-tolerant, like notes and priority below: a row from a server
        // still carrying the pre-v15 column list has none of these, and what
        // it means by that is exactly the defaults.
        recurFrom: (m['recur_from'] as String?) ?? RecurFrom.schedule,
        recurLead: (m['recur_lead'] as num?)?.toInt(),
        recurText: m['recur_text'] as String?,
        recurNotes: m['recur_notes'] as String?,
        groupUuid: m['group_uuid'] as String?,
        eventUuid: m['event_uuid'] as String?,
        // Null-tolerant: a row that arrived from a server still carrying the
        // pre-v11 column list has neither of these.
        notes: (m['notes'] as String?) ?? '',
        priority: (m['priority'] as num?)?.toInt() ?? 0,
        audio: m['audio'] as String?,
        audioMs: (m['audio_ms'] as num?)?.toInt(),
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// A document attached to a task.
///
/// This row is *metadata only*. The bytes live outside the database, in a
/// content-addressed file named after [sha256], and they are deliberately not
/// part of sync: the protocol is one JSON round trip of rows, and pushing
/// megabytes through it would make every sync wait on the largest file anyone
/// ever attached.
///
/// So the row syncs and the file does not, which means a device can hold an
/// attachment it has no bytes for. That state is shown rather than hidden -
/// see [AttachmentStore.hasLocal]. It is also what a later blob channel would
/// resolve, and [sha256] is already the address it would fetch by.
class Attachment implements SyncRow {
  @override
  final String uuid;

  /// The task this belongs to, or empty when it belongs to a calendar event.
  ///
  /// Two nullable owner columns rather than one polymorphic pair of
  /// (owner_type, owner_id): the sync protocol copies columns verbatim and has
  /// no notion of a discriminator, so a typo'd type string would sync happily
  /// and orphan the row on the peer. Exactly one of these is set; [ownerUuid]
  /// is the accessor that does not care which.
  final String taskUuid;

  /// The calendar event this belongs to, or null when it belongs to a task.
  final String? eventUuid;

  /// The name as the user chose it. Not what the file is called on disk - that
  /// is [sha256], so two tasks attaching the same document share one copy.
  final String filename;

  final int size;
  final String sha256;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const Attachment({
    required this.uuid,
    this.taskUuid = '',
    this.eventUuid,
    required this.filename,
    required this.size,
    required this.sha256,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  /// Whichever row owns this attachment.
  String get ownerUuid => eventUuid ?? taskUuid;

  @override
  bool get isDeleted => deletedAt != null;

  /// The extension, uppercased, for the little type tag on the row. Empty for a
  /// file with no extension, which is rare enough not to deserve a placeholder.
  String get kind {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0 || dot == filename.length - 1) return '';
    return filename.substring(dot + 1).toUpperCase();
  }

  Attachment copyWith({
    String? filename,
    String? updatedAt,
    String? deletedAt,
  }) =>
      Attachment(
        uuid: uuid,
        taskUuid: taskUuid,
        eventUuid: eventUuid,
        filename: filename ?? this.filename,
        size: size,
        sha256: sha256,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'task_uuid': taskUuid,
        'event_uuid': eventUuid,
        'filename': filename,
        'size': size,
        'sha256': sha256,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static Attachment fromMap(Map<String, Object?> m) => Attachment(
        uuid: m['uuid']! as String,
        taskUuid: (m['task_uuid'] as String?) ?? '',
        eventUuid: m['event_uuid'] as String?,
        filename: m['filename']! as String,
        size: (m['size'] as num?)?.toInt() ?? 0,
        sha256: m['sha256']! as String,
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// A titled, timestamped note in a workspace's journal.
///
/// Unlike a task, a journal entry is not something to *do* - it is a record of
/// what happened, or what you were thinking, kept in the order it was written.
/// It is per-workspace, like a [ParkedGroup] and unlike a global [SideThought]:
/// a running log belongs to the thing you are working on.
///
/// Encryption is **optional**: the journal is plaintext until the user sets a
/// password, at which point every entry is re-encrypted and new ones follow.
/// [encrypted] records, per row, which of the two [title]/[text] are: AES-GCM
/// ciphertext when true (see `journal_crypto.dart`), plain UTF-8 when false. The
/// model itself stays oblivious to the crypto - it stores and moves opaque
/// strings and a flag - which keeps the crypto in one place and the sync path
/// unchanged. The flag matters for mixed and synced state: a device without the
/// password can still tell an encrypted row it cannot read from a plaintext one
/// it can.
///
/// [createdAt] is both the timestamp shown and the sort key. Editing an entry
/// moves [updatedAt] but deliberately leaves [createdAt] where it was, so fixing
/// a typo an hour later does not reshuffle the log or relabel when the thing was
/// actually written.
class JournalEntry implements SyncRow {
  @override
  final String uuid;
  final String workspaceUuid;

  /// The entry's title - ciphertext when [encrypted], plaintext otherwise.
  final String title;

  /// The entry's body - ciphertext when [encrypted], plaintext otherwise.
  final String text;

  /// Whether [title] and [text] are AES-GCM ciphertext (a password was set when
  /// this row was last written) rather than plain UTF-8.
  final bool encrypted;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const JournalEntry({
    required this.uuid,
    required this.workspaceUuid,
    this.title = '',
    required this.text,
    this.encrypted = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  /// Local time, for display and grouping. The stored stamp is already a
  /// local-offset RFC 3339 (see [nowStamp]); parsing back to local keeps the
  /// wall-clock reading intact even when the entry was written in another zone.
  DateTime? get createdAtTime => DateTime.tryParse(createdAt)?.toLocal();

  JournalEntry copyWith({
    String? title,
    String? text,
    bool? encrypted,
    String? updatedAt,
    String? deletedAt,
    bool clearDeleted = false,
  }) =>
      JournalEntry(
        uuid: uuid,
        workspaceUuid: workspaceUuid,
        title: title ?? this.title,
        text: text ?? this.text,
        encrypted: encrypted ?? this.encrypted,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'workspace_uuid': workspaceUuid,
        'title': title,
        'text': text,
        'encrypted': encrypted ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static JournalEntry fromMap(Map<String, Object?> m) => JournalEntry(
        uuid: m['uuid']! as String,
        workspaceUuid: m['workspace_uuid']! as String,
        title: (m['title'] as String?) ?? '',
        text: m['text']! as String,
        encrypted: ((m['encrypted'] as num?)?.toInt() ?? 0) != 0,
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// A recording a row points at: the SHA-256 of its bytes and how long it
/// runs. The bytes live in the device's `blobs` table and on the server
/// (`server/blobs.js`), never in a synced row - see `voice_notes.dart`.
class VoiceNote {
  const VoiceNote(this.sha256, this.ms);

  final String sha256;
  final int? ms;

  /// `0:42`, or empty when the length is not known.
  String get length {
    final m = ms;
    if (m == null) return '';
    final secs = (m / 1000).round();
    return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
  }
}

/// A timed notification (Marco, 2026-12-14): words, a time, and optionally
/// a repeat - "take the pills, every day at 21:00". Not a task and not a
/// thought: nothing to tick or resolve, it only says something at a time.
///
/// A repeating one is **one row, expanded on the way out**, the way a
/// repeating calendar event is: [at] is the first occurrence, [Recur.nth]
/// counts the rest from it, and nothing is written when one fires. So no
/// device has to advance it, and the server (push.js) and every device
/// agree on when it goes off with nothing synced between them. A one-off
/// whose time has passed is simply over.
class Ping implements SyncRow {
  @override
  final String uuid;
  final String text;

  /// The first occurrence, a UTC instant ([reminderStamp]).
  final String at;

  /// One of [Recur.rules], or null for a one-off. A rule this build does
  /// not know reads as a one-off.
  final String? recur;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const Ping({
    required this.uuid,
    required this.text,
    required this.at,
    this.recur,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  DateTime? get atTime => DateTime.tryParse(at)?.toLocal();

  String? get _rule => Recur.rules.contains(recur) ? recur : null;

  bool get repeats => _rule != null;

  /// Occurrences in ([from], [to]], oldest first. Capped, so a minutely
  /// question about a daily ping from years ago costs a handful of steps.
  List<DateTime> occurrencesIn(DateTime from, DateTime to) {
    final anchor = atTime;
    if (anchor == null) return const [];
    final rule = _rule;
    if (rule == null) {
      return anchor.isAfter(from) && !anchor.isAfter(to) ? [anchor] : const [];
    }
    final out = <DateTime>[];
    for (var n = _firstStep(anchor, rule, from), i = 0; i < 1000; n++, i++) {
      // nth(0), not the anchor: a weekday ping set for a Sunday starts on
      // the Monday.
      final occ = Recur.nth(anchor, rule, n);
      if (occ == null || occ.isAfter(to)) break;
      if (occ.isAfter(from)) out.add(occ);
    }
    return out;
  }

  /// The next [count] occurrences after [now].
  List<DateTime> upcoming(DateTime now, {int count = 1}) {
    final anchor = atTime;
    if (anchor == null) return const [];
    final rule = _rule;
    if (rule == null) return anchor.isAfter(now) ? [anchor] : const [];
    final out = <DateTime>[];
    for (
      var n = _firstStep(anchor, rule, now), i = 0;
      i < 2000 && out.length < count;
      n++, i++
    ) {
      final occ = Recur.nth(anchor, rule, n);
      if (occ == null) break;
      if (occ.isAfter(now)) out.add(occ);
    }
    return out;
  }

  /// When it next goes off, or null for a one-off that is over.
  DateTime? nextAfter(DateTime now) {
    final next = upcoming(now);
    return next.isEmpty ? null : next.first;
  }

  /// Steps to skip before looking - an underestimate, so nothing is missed.
  /// `firstStep` in push.js is the same.
  static int _firstStep(DateTime anchor, String rule, DateTime from) {
    final days = from.difference(anchor).inHours / 24;
    if (days <= 0) return 0;
    final guess = switch (rule) {
      Recur.daily => days,
      Recur.weekly => days / 7,
      Recur.weekdays => days / 7 * 5,
      Recur.monthly => days / 31,
      Recur.yearly => days / 366,
      _ => 0.0,
    };
    return (guess.floor() - 2).clamp(0, 1 << 30);
  }

  Ping copyWith({
    String? text,
    String? at,
    String? recur,
    bool clearRecur = false,
    String? updatedAt,
    String? deletedAt,
  }) => Ping(
    uuid: uuid,
    text: text ?? this.text,
    at: at ?? this.at,
    recur: clearRecur ? null : recur ?? this.recur,
    createdAt: createdAt,
    updatedAt: updatedAt ?? nowStamp(),
    deletedAt: deletedAt ?? this.deletedAt,
  );

  @override
  Map<String, Object?> toMap() => {
    'uuid': uuid,
    'text': text,
    'at': at,
    'recur': recur,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'deleted_at': deletedAt,
  };

  /// Nullable-tolerant: the server's columns are all nullable.
  static Ping fromMap(Map<String, Object?> m) => Ping(
    uuid: m['uuid']! as String,
    text: (m['text'] as String?) ?? '',
    at: (m['at'] as String?) ?? (m['updated_at']! as String),
    recur: m['recur'] as String?,
    createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
    updatedAt: m['updated_at']! as String,
    deletedAt: m['deleted_at'] as String?,
  );
}

class SideThought implements SyncRow {
  @override
  final String uuid;
  final String text;
  final String createdAt;

  /// Side thoughts are never hard-deleted - discarding one resolves it, so the
  /// full history stays in the database.
  final String? resolvedAt;

  /// A recording of it: the SHA-256 of the bytes, or null for a typed one.
  /// [text] may then be empty - said aloud, nothing written. See [VoiceNote].
  final String? audio;
  final int? audioMs;

  /// A reminder on the thought (v22): "keys, in 10 minutes". The same stamp
  /// as [Task.remindAt] - a UTC instant from `reminderStamp`. It fires while
  /// the thought is in the pile; resolving it is what dealing with it means.
  final String? remindAt;

  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const SideThought({
    required this.uuid,
    required this.text,
    required this.createdAt,
    this.resolvedAt,
    this.audio,
    this.audioMs,
    this.remindAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  DateTime? get remindAtTime {
    final parsed = remindAt == null ? null : DateTime.tryParse(remindAt!);
    return parsed?.toLocal();
  }

  /// Armed and in the past, on a thought still in the pile - [Task.isDue]'s
  /// rule.
  bool isDue([DateTime? now]) {
    final at = remindAtTime;
    if (at == null || resolvedAt != null || isDeleted) return false;
    return !at.isAfter(now ?? DateTime.now());
  }

  /// The voice note, or null.
  VoiceNote? get voice => audio == null ? null : VoiceNote(audio!, audioMs);

  SideThought copyWith({
    String? text,
    String? resolvedAt,
    String? remindAt,
    bool clearRemind = false,
    String? updatedAt,
    String? deletedAt,
  }) =>
      SideThought(
        uuid: uuid,
        text: text ?? this.text,
        createdAt: createdAt,
        resolvedAt: resolvedAt ?? this.resolvedAt,
        audio: audio,
        audioMs: audioMs,
        remindAt: clearRemind ? null : remindAt ?? this.remindAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'text': text,
        'created_at': createdAt,
        'resolved_at': resolvedAt,
        'audio': audio,
        'audio_ms': audioMs,
        'remind_at': remindAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static SideThought fromMap(Map<String, Object?> m) => SideThought(
        uuid: m['uuid']! as String,
        text: m['text']! as String,
        createdAt: m['created_at']! as String,
        resolvedAt: m['resolved_at'] as String?,
        audio: m['audio'] as String?,
        audioMs: (m['audio_ms'] as num?)?.toInt(),
        remindAt: m['remind_at'] as String?,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// A named, coloured container for calendar events.
///
/// Two kinds, distinguished by [workspaceUuid]:
///
///   - **A workspace's calendar** carries that workspace's uuid, and takes its
///     name and colour from the workspace rather than from its own columns -
///     one source of truth, so renaming a workspace cannot leave a stale
///     calendar name behind.
///   - **A standalone calendar** ("Workout") has no workspace and owns its name
///     and colour outright.
///
/// A workspace calendar's [uuid] *is* its workspace's uuid. That looks like a
/// shortcut and is actually the point: the row is provisioned lazily, and
/// deriving the id means two devices that each provision it while offline
/// produce the same row rather than two duplicates sync can only keep as
/// siblings.
class Calendar implements SyncRow {
  @override
  final String uuid;

  /// The workspace this mirrors, or null for a standalone calendar.
  final String? workspaceUuid;

  /// Ignored for a workspace calendar - see the class comment.
  final String name;
  final String color;

  /// Default lead time for this calendar's events, in minutes before the start.
  /// Null means this calendar never notifies. An event can override either way.
  final int? notifyMinutes;

  final int sortOrder;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const Calendar({
    required this.uuid,
    this.workspaceUuid,
    required this.name,
    required this.color,
    this.notifyMinutes,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  bool get isWorkspaceCalendar => workspaceUuid != null;

  /// The calendar a workspace owns. Deterministic, so two devices agree.
  static Calendar forWorkspace(Workspace ws, {String? at}) {
    final stamp = at ?? nowStamp();
    return Calendar(
      uuid: ws.uuid,
      workspaceUuid: ws.uuid,
      name: ws.name,
      color: ws.color,
      sortOrder: ws.sortOrder,
      createdAt: stamp,
      updatedAt: stamp,
    );
  }

  Calendar copyWith({
    String? name,
    String? color,
    int? notifyMinutes,
    bool clearNotify = false,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
    bool clearDeleted = false,
  }) =>
      Calendar(
        uuid: uuid,
        workspaceUuid: workspaceUuid,
        name: name ?? this.name,
        color: color ?? this.color,
        notifyMinutes:
            clearNotify ? null : (notifyMinutes ?? this.notifyMinutes),
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: clearDeleted ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'workspace_uuid': workspaceUuid,
        'name': name,
        'color': color,
        'notify_minutes': notifyMinutes,
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static Calendar fromMap(Map<String, Object?> m) => Calendar(
        uuid: m['uuid']! as String,
        workspaceUuid: m['workspace_uuid'] as String?,
        name: (m['name'] as String?) ?? '',
        color: (m['color'] as String?) ?? '#6c8cff',
        notifyMinutes: (m['notify_minutes'] as num?)?.toInt(),
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// One block of time on a calendar.
///
/// [startAt] and [endAt] are instants in UTC, for the same reason reminders are
/// (see [reminderStamp]): an event is a moment, so the moment is what has to
/// survive travelling to another timezone - not the wall-clock reading.
class CalendarEvent implements SyncRow {
  @override
  final String uuid;
  final String calendarUuid;

  /// Required, unlike the description: an untitled block on a week grid is
  /// unreadable at the size these are drawn at.
  final String title;

  final String description;

  final String startAt;
  final String endAt;

  /// Minutes before [startAt] to notify.
  ///
  /// Null inherits the calendar's rule; [notifySilent] means this event stays
  /// quiet even when its calendar notifies. A sentinel rather than a second
  /// boolean column because it syncs as one value - two columns can disagree
  /// after a merge, and "override = true, minutes = null" has no meaning.
  final int? notifyMinutes;

  static const notifySilent = -1;

  /// A whole day (or run of days) rather than a span of hours.
  ///
  /// The times are still real instants and still say everything: an all-day
  /// event starts at **00:00 local on its first day and ends at 00:00 on the
  /// day after its last**, which is the exclusive end .ics already uses and
  /// what makes every existing overlap test go on working untouched. The flag
  /// is not a second source of truth for *when* - it says how to draw it and
  /// how to notify for it, which are the two things the instants cannot say.
  final bool allDay;

  /// How this block repeats, or null for a one-off. One of [Recur.rules].
  ///
  /// The stored row is the **series**, and its `start_at` / `end_at` are the
  /// first occurrence. Every later occurrence is produced on the way out of the
  /// store by [occurrencesBetween] and is never written, which is what keeps a
  /// weekly stand-up one row rather than fifty-two.
  ///
  /// Deliberately unlike [Task.recur], which spawns each occurrence as a real
  /// row. A task occurrence has state of its own - it gets completed, and that
  /// completion is what History is made of - so it has to exist. A block has
  /// none: it is a span of time with a title, identical every week, and writing
  /// out a year of them would be a year of rows to migrate the day the title
  /// changes.
  final String? recur;

  /// The stored row this was expanded from, or null if this *is* the stored
  /// row (including for the first occurrence of a series, which is).
  ///
  /// Not a column and never written. It exists so that a write reached through
  /// an occurrence - deleting it, editing it - lands on the series with the
  /// series' own times, instead of quietly moving the series to whichever
  /// Tuesday the user happened to be looking at. Use [stored] for that; the
  /// uuid is the same either way, so anything keyed on uuid (its attachments,
  /// the todos planned into it) needs no special handling at all.
  final CalendarEvent? series;

  /// The subscription this was written by, or null for an event made here.
  ///
  /// Non-null means **read-only**, and the column is how the app knows: the
  /// feed is the authority for the row, so an edit made here would be undone
  /// by the next refresh without a word. Every write path in the UI checks
  /// [fromFeed] and offers nothing instead - which is also what makes it safe
  /// for a feed to land in a calendar that has events of your own on it.
  final String? feedUuid;

  /// The series this row stands in for one occurrence of, or null for a row
  /// that is not an exception (v23).
  ///
  /// An occurrence changed on its own - "only this one" - is written as a row
  /// of its own, and [occurrenceAt] says which occurrence it replaces. The
  /// series keeps every other one. Rows rather than a list on the series, so
  /// that moving Tuesday's on one device and skipping Thursday's on another
  /// are two writes that both survive a merge; and an ordinary event row, so
  /// that everything which reads a block - the grid, the session, the
  /// notification schedule, attachments - reads this one with no second path.
  /// The id is derived ([exceptionUuid]) because two devices changing the same
  /// occurrence offline must be writing the same row.
  ///
  /// An exception counts only while [occurrenceAt] is still an occurrence of
  /// a live series (see `LocalStore._exceptions`). Moving the series or
  /// changing its rule therefore lets go of them all, rather than leaving a
  /// moved Tuesday standing beside a series that no longer has a Tuesday.
  final String? seriesUuid;

  /// The start the occurrence had in the series, as a [reminderStamp] - the
  /// one this row replaces. Not when the row now starts: that is [startAt].
  final String? occurrenceAt;

  /// The occurrence is skipped: "delete only this one". The row is kept
  /// rather than tombstoned, because a tombstone would put the occurrence
  /// back. Nullable in both databases for `recur_from`'s reason - an older
  /// peer's push carries no value - and null reads as false.
  final bool cancelled;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const CalendarEvent({
    required this.uuid,
    required this.calendarUuid,
    required this.title,
    this.description = '',
    required this.startAt,
    required this.endAt,
    this.notifyMinutes,
    this.allDay = false,
    this.recur,
    this.series,
    this.feedUuid,
    this.seriesUuid,
    this.occurrenceAt,
    this.cancelled = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  /// Written by a subscription, and therefore not editable here.
  bool get fromFeed => feedUuid != null;

  /// True for an occurrence that was expanded out of a series.
  bool get isOccurrence => series != null;

  /// True for a row that repeats - the series itself, or one of its
  /// occurrences.
  bool get repeats => recur != null;

  /// True for a row standing in for one occurrence of a series.
  bool get isException => seriesUuid != null;

  /// Part of a series one way or the other: an occurrence of it, the series
  /// itself, or one occurrence changed on its own. What decides whether a
  /// change has to ask "this one, or all of them".
  bool get inSeries => repeats || isException;

  /// The uuid of the series this belongs to, or null for a one-off.
  String? get seriesId => isException ? seriesUuid : (repeats ? uuid : null);

  /// Namespace for [exceptionUuid]. A fixed constant, so two devices agree.
  static const exceptionNamespace = '0b7e4f52-91c3-5d6a-a8e2-7c4d1f3b6e90';

  /// The id of the row that replaces the occurrence of [seriesUuid] starting
  /// at [occurrenceAt]. Derived, never generated - see [seriesUuid].
  static String exceptionUuid(String seriesUuid, String occurrenceAt) =>
      _uuid.v5(exceptionNamespace, '$seriesUuid|$occurrenceAt');

  /// This occurrence as a row of its own, not yet written: what "only this
  /// one" edits. Same times, title and everything else as the occurrence on
  /// screen, no rule, and pointing back at its series. An exception is
  /// already that row and returns itself.
  CalendarEvent detached({String? stamp}) {
    if (isException || !repeats) return this;
    final now = stamp ?? nowStamp();
    return CalendarEvent(
      uuid: exceptionUuid(uuid, startAt),
      calendarUuid: calendarUuid,
      title: title,
      description: description,
      startAt: startAt,
      endAt: endAt,
      notifyMinutes: notifyMinutes,
      allDay: allDay,
      seriesUuid: uuid,
      occurrenceAt: startAt,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// The row to write when a change is made through this event. For an
  /// occurrence that is the series it came from; for anything else, itself.
  CalendarEvent get stored => series ?? this;

  /// The same event moved by however far [from] to [to] is on the calendar
  /// and the clock - days, then minutes - rather than by a [Duration]: a
  /// block dragged from Friday 09:00 to Monday 09:00 across a DST change has
  /// to land at 09:00, not 08:00. Applied to [stored], so moving one
  /// occurrence of a series moves the series the same distance; that is what
  /// the editor already says ("applies to the series").
  CalendarEvent shiftedBy(DateTime from, DateTime to, {required String stamp}) {
    final base = stored;
    final start = shiftWallClock(base.start, from, to);
    return base.copyWith(
      startAt: reminderStamp(start),
      endAt: reminderStamp(start.add(base.end.difference(base.start))),
      updatedAt: stamp,
    );
  }

  /// This event with one end moved: the [start] or the end that was at
  /// [from] now at [to], the other end left where it is. Applied to the
  /// stored row the way [shiftedBy] is, so stretching Tuesday's occurrence
  /// stretches the series. Null when it would leave the event less than
  /// [minLength] long - an end dragged past the other one is not a request.
  CalendarEvent? resizedBy(
    DateTime from,
    DateTime to, {
    required bool start,
    required String stamp,
    Duration minLength = const Duration(minutes: 15),
  }) {
    final base = stored;
    final s = start ? shiftWallClock(base.start, from, to) : base.start;
    final e = start ? base.end : shiftWallClock(base.end, from, to);
    if (e.difference(s) < minLength) return null;
    return base.copyWith(
      startAt: reminderStamp(s),
      endAt: reminderStamp(e),
      updatedAt: stamp,
    );
  }

  /// A key that distinguishes two occurrences of one series, which share a
  /// uuid. Occurrence uuids are deliberately *not* derived the way
  /// [Task.nextOccurrence]'s are: derivation exists so that two devices writing
  /// the same row agree on its id, and nothing here is ever written.
  String get instanceKey => '$uuid@$startAt';

  /// The occurrences of this event that overlap `[from, to)`, in order.
  ///
  /// A one-off yields itself when it overlaps and nothing when it does not, so
  /// callers can run everything through this without asking which kind they
  /// hold.
  ///
  /// Each occurrence keeps the series' duration and is stepped with
  /// [Recur.next], which is calendar arithmetic in local time - so a 09:00
  /// block is still at 09:00 on the far side of a DST boundary rather than
  /// sliding to 08:00 for half the year.
  ///
  /// [except] holds the starts ([startAt] stamps) of occurrences that have an
  /// exception row standing in for them, which are left out - the exception
  /// is drawn instead, or nothing is when it skips the occurrence.
  List<CalendarEvent> occurrencesBetween(
    DateTime from,
    DateTime to, {
    Set<String> except = const {},
  }) {
    final rule = recur;
    if (rule == null) {
      return start.isBefore(to) && end.isAfter(from) ? [this] : const [];
    }

    final length = duration;
    final anchor = start;
    final out = <CalendarEvent>[];

    // Counted from the anchor rather than walked one at a time - see
    // [Recur.nth], which is what keeps a monthly block on the 31st.
    //
    // Two caps, because a series has no end date and the window can be a long
    // way from where it started. Neither is reachable with a real calendar: a
    // year view of a daily block is 365 occurrences, and 20000 steps is a
    // daily block started fifty years ago.
    for (var n = 0; n < _maxSteps; n++) {
      // An unknown rule yields nothing beyond the first occurrence rather than
      // looping: a row written by a newer version reads as a one-off here, not
      // as an error. The first occurrence is the stored row itself, so it does
      // not depend on understanding the rule at all.
      final at = n == 0 ? anchor : Recur.nth(anchor, rule, n);
      if (at == null) break;
      if (!at.isBefore(to)) break;
      if (at.add(length).isAfter(from) &&
          !except.contains(n == 0 ? startAt : reminderStamp(at))) {
        out.add(n == 0 ? this : _occurrenceAt(at, length));
        if (out.length >= _maxOccurrences) break;
      }
    }
    return out;
  }

  static const _maxSteps = 20000;
  static const _maxOccurrences = 500;

  CalendarEvent _occurrenceAt(DateTime at, Duration length) => CalendarEvent(
        uuid: uuid,
        calendarUuid: calendarUuid,
        title: title,
        description: description,
        startAt: reminderStamp(at),
        endAt: reminderStamp(at.add(length)),
        notifyMinutes: notifyMinutes,
        allDay: allDay,
        recur: recur,
        series: stored,
        feedUuid: feedUuid,
        createdAt: createdAt,
        updatedAt: updatedAt,
        deletedAt: deletedAt,
      );

  /// The first occurrence that has not finished by [now], or null for a series
  /// whose rule is unknown. This is what the notification schedule arms: only
  /// ever one instant per series, because handing the OS a year of them would
  /// be a year of alarms to cancel every time the row is touched. [except] is
  /// [occurrencesBetween]'s.
  CalendarEvent? nextOccurrence([
    DateTime? now,
    Set<String> except = const {},
  ]) {
    final at = now ?? DateTime.now();
    if (recur == null) return end.isAfter(at) ? this : null;
    final found = occurrencesBetween(
      at,
      at.add(const Duration(days: 366)),
      except: except,
    );
    return found.isEmpty ? null : found.first;
  }

  /// Whether the series has an occurrence starting exactly at [stamp] - which
  /// is what keeps an exception attached to it. False for a one-off.
  bool hasOccurrenceAt(String stamp) {
    if (recur == null) return false;
    final at = DateTime.tryParse(stamp)?.toLocal();
    if (at == null) return false;
    return occurrencesBetween(at, at.add(const Duration(milliseconds: 1)))
        .any((o) => o.startAt == stamp);
  }

  DateTime get start => DateTime.tryParse(startAt)?.toLocal() ?? DateTime.now();
  DateTime get end => DateTime.tryParse(endAt)?.toLocal() ?? start;

  Duration get duration => end.difference(start);

  /// Whether a whole calendar day - one midnight to the next - falls inside
  /// this, which is what moves it out of the hour grid and into the spanning
  /// band at the top.
  ///
  /// **Crossing midnight is not enough**, and that is the whole point of the
  /// test. A shift from 22:00 to 04:00 is a night, not a multi-day event; in
  /// the band it loses the hour it starts and the hour it ends, which is all
  /// anybody wanted to know about it. The grid draws it as the two segments it
  /// actually is. What genuinely cannot be drawn in the columns is a block with
  /// a day *entirely* inside it - that one would be 24 hours of scrolling past
  /// the same block, which is what the band is for.
  ///
  /// An all-day event satisfies this by construction (midnight to the next
  /// midnight is exactly one whole day), so nothing special is needed for the
  /// single-day case. The grid still tests [allDay] as well, because that is
  /// the question being asked and leaning on the coincidence would trap
  /// whoever changes this next.
  bool get spansWholeDay {
    final s = start;
    final midnight = DateTime(s.year, s.month, s.day);
    // The first midnight at or after the start. Built from the parts rather
    // than by adding a Duration: a day is 23 or 25 hours twice a year.
    final from = midnight.isAtSameMomentAs(s)
        ? midnight
        : DateTime(s.year, s.month, s.day + 1);
    final to = DateTime(from.year, from.month, from.day + 1);
    return !to.isAfter(end);
  }

  /// Resolved lead time, given the calendar this sits on. Null means silent.
  ///
  /// An all-day event does **not** inherit its calendar's rule. That rule is a
  /// lead time before a start, and an all-day event's start is midnight, so
  /// "an hour before" on the Work calendar would fire at 23:00 the night
  /// before for every birthday and every day off. It still honours a lead set
  /// on the event itself, which is the only place someone can have meant it.
  Duration? notifyLead(Calendar? calendar) {
    final own = notifyMinutes;
    if (own == notifySilent) return null;
    if (allDay && own == null) return null;
    final minutes = own ?? calendar?.notifyMinutes;
    if (minutes == null || minutes < 0) return null;
    return Duration(minutes: minutes);
  }

  /// When the OS should fire for this event, or null if it should not.
  DateTime? notifyAt(Calendar? calendar) {
    final lead = notifyLead(calendar);
    if (lead == null) return null;
    return start.subtract(lead);
  }

  /// Always builds from [stored], so a change made through an occurrence edits
  /// the series and keeps the series' own times unless it is explicitly given
  /// new ones.
  CalendarEvent copyWith({
    String? calendarUuid,
    String? title,
    String? description,
    String? startAt,
    String? endAt,
    int? notifyMinutes,
    bool clearNotify = false,
    bool? allDay,
    String? recur,
    bool clearRecur = false,
    bool? cancelled,
    String? updatedAt,
    String? deletedAt,
    bool clearDeleted = false,
  }) {
    final base = stored;
    return CalendarEvent(
      uuid: base.uuid,
      calendarUuid: calendarUuid ?? base.calendarUuid,
      title: title ?? base.title,
      description: description ?? base.description,
      startAt: startAt ?? base.startAt,
      endAt: endAt ?? base.endAt,
      notifyMinutes:
          clearNotify ? null : (notifyMinutes ?? base.notifyMinutes),
      allDay: allDay ?? base.allDay,
      recur: clearRecur ? null : (recur ?? base.recur),
      feedUuid: base.feedUuid,
      seriesUuid: base.seriesUuid,
      occurrenceAt: base.occurrenceAt,
      cancelled: cancelled ?? base.cancelled,
      createdAt: base.createdAt,
      updatedAt: updatedAt ?? nowStamp(),
      deletedAt: clearDeleted ? null : (deletedAt ?? base.deletedAt),
    );
  }

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'calendar_uuid': calendarUuid,
        'title': title,
        'description': description,
        'start_at': stored.startAt,
        'end_at': stored.endAt,
        'notify_minutes': notifyMinutes,
        'all_day': allDay ? 1 : 0,
        'recur': recur,
        'feed_uuid': feedUuid,
        'series_uuid': seriesUuid,
        'occurrence_at': occurrenceAt,
        'cancelled': cancelled ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static CalendarEvent fromMap(Map<String, Object?> m) => CalendarEvent(
        uuid: m['uuid']! as String,
        calendarUuid: m['calendar_uuid']! as String,
        title: m['title']! as String,
        description: (m['description'] as String?) ?? '',
        startAt: m['start_at']! as String,
        endAt: m['end_at']! as String,
        notifyMinutes: (m['notify_minutes'] as num?)?.toInt(),
        allDay: ((m['all_day'] as num?)?.toInt() ?? 0) != 0,
        recur: m['recur'] as String?,
        feedUuid: m['feed_uuid'] as String?,
        seriesUuid: m['series_uuid'] as String?,
        occurrenceAt: m['occurrence_at'] as String?,
        cancelled: ((m['cancelled'] as num?)?.toInt() ?? 0) != 0,
        createdAt: m['created_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// A calendar someone else publishes, subscribed to by its address.
///
/// The row is the *subscription*: where to fetch, which calendar the events
/// land in, and whether they may notify. It syncs, so subscribing on one
/// device subscribes every device, and each of them refreshes it - the events
/// they write have derived ids (see feeds.dart), so two devices refreshing the
/// same feed write the same rows rather than two copies.
///
/// [calendarUuid] can be a calendar made for the feed or one that already
/// existed - a workspace's own, say. The events carry [CalendarEvent.feedUuid]
/// either way, which is what keeps them read-only and what a refresh
/// reconciles against, so they can share a calendar with events made here
/// without either being mistaken for the other.
///
/// When it was last fetched is **not** here. That is a fact about one device,
/// and writing it on every refresh would be a row synced every half hour by
/// every device for nothing; it lives in device-local settings.
class CalendarFeed implements SyncRow {
  @override
  final String uuid;
  final String calendarUuid;
  final String name;

  /// The address as entered, `webcal://` and all. [fetchUri] is what is
  /// actually requested.
  final String url;

  /// Whether its events may notify. Off by default: the phone with Google
  /// Calendar on it is already going to alert for the same meeting, and two
  /// alerts for one event is worse than none.
  final bool alerts;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const CalendarFeed({
    required this.uuid,
    required this.calendarUuid,
    required this.name,
    required this.url,
    this.alerts = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  /// `webcal://` is only a hint to the OS about which app should open the
  /// link; the calendar itself is served over https.
  Uri? get fetchUri => feedUri(url);

  CalendarFeed copyWith({
    String? calendarUuid,
    String? name,
    String? url,
    bool? alerts,
    String? updatedAt,
    String? deletedAt,
  }) =>
      CalendarFeed(
        uuid: uuid,
        calendarUuid: calendarUuid ?? this.calendarUuid,
        name: name ?? this.name,
        url: url ?? this.url,
        alerts: alerts ?? this.alerts,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'calendar_uuid': calendarUuid,
        'name': name,
        'url': url,
        'alerts': alerts ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  /// Every column nullable in the database and read with a default here, for
  /// the reason `recur_from` is: the server's merge writes `row[field] ?? null`
  /// for each column it knows, so NOT NULL on either side is one malformed peer
  /// away from a constraint failure that aborts a whole merge.
  static CalendarFeed fromMap(Map<String, Object?> m) => CalendarFeed(
        uuid: m['uuid']! as String,
        calendarUuid: (m['calendar_uuid'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        url: (m['url'] as String?) ?? '',
        alerts: ((m['alerts'] as num?)?.toInt() ?? 0) != 0,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// What a typed or pasted calendar address means, or null if it is not one.
///
/// `webcal://` and `webcals://` become https - they only exist to tell the OS
/// which app should open the link. No scheme at all is taken as https, which
/// is what every calendar service publishes on.
Uri? feedUri(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  final lower = s.toLowerCase();
  if (lower.startsWith('webcals://')) {
    s = 'https://${s.substring(10)}';
  } else if (lower.startsWith('webcal://')) {
    s = 'https://${s.substring(9)}';
  } else if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    s = 'https://$s';
  }
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}

/// The shopping list: one throwaway list the app opens on while it is open.
///
/// There is at most one *current* list - the newest that is not archived - and
/// that is a rule every device works out for itself, so nothing needs to keep
/// it exclusive. Finishing archives it ([archivedAt]); the archive is read-only.
/// See *The shopping list* in ROADMAP.md.
class ShoppingList implements SyncRow {
  @override
  final String uuid;
  final String name;

  /// When it was finished. Null is the open list.
  final String? archivedAt;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const ShoppingList({
    required this.uuid,
    required this.name,
    this.archivedAt,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  bool get isArchived => archivedAt != null;

  ShoppingList copyWith({
    String? name,
    String? archivedAt,
    bool clearArchived = false,
    String? updatedAt,
    String? deletedAt,
  }) =>
      ShoppingList(
        uuid: uuid,
        name: name ?? this.name,
        archivedAt: clearArchived ? null : archivedAt ?? this.archivedAt,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'name': name,
        'archived_at': archivedAt,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  /// Nullable-tolerant for the reason [CalendarFeed.fromMap] is.
  static ShoppingList fromMap(Map<String, Object?> m) => ShoppingList(
        uuid: m['uuid']! as String,
        name: (m['name'] as String?) ?? '',
        archivedAt: m['archived_at'] as String?,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// One line on a [ShoppingList]. Text only - "2× milk" is text.
class ListItem implements SyncRow {
  @override
  final String uuid;
  final String listUuid;
  final String text;

  /// When it was ticked; null is still to get. A ticked item stays on the
  /// list, in the Ticked section, rather than going anywhere.
  final String? checkedAt;

  final int sortOrder;

  /// A section's heading - "Rewe", "for tonight" - rather than a thing to get.
  /// It is a row in the order like any item, and the items after it, up to
  /// the next heading, are its section; a heading is never ticked. A row
  /// rather than a column on every item, so a section is renamed in one
  /// write and an item moves between sections by being dragged.
  final bool isSection;

  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const ListItem({
    required this.uuid,
    required this.listUuid,
    required this.text,
    this.checkedAt,
    this.sortOrder = 0,
    this.isSection = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  bool get isChecked => checkedAt != null;

  /// [clearChecked] unticks: `copyWith` cannot otherwise tell "leave alone"
  /// from "set back to null".
  ListItem copyWith({
    String? listUuid,
    String? text,
    String? checkedAt,
    bool clearChecked = false,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
  }) =>
      ListItem(
        uuid: uuid,
        listUuid: listUuid ?? this.listUuid,
        text: text ?? this.text,
        checkedAt: clearChecked ? null : checkedAt ?? this.checkedAt,
        sortOrder: sortOrder ?? this.sortOrder,
        isSection: isSection,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'list_uuid': listUuid,
        'text': text,
        'checked_at': checkedAt,
        'sort_order': sortOrder,
        'section': isSection ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static ListItem fromMap(Map<String, Object?> m) => ListItem(
        uuid: m['uuid']! as String,
        listUuid: (m['list_uuid'] as String?) ?? '',
        text: (m['text'] as String?) ?? '',
        checkedAt: m['checked_at'] as String?,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        isSection: (m['section'] as num?) == 1,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// [items] (in their order) as runs: the items before the first heading
/// under a null heading, then each heading with the items after it.
List<(ListItem?, List<ListItem>)> listSections(List<ListItem> items) {
  final out = <(ListItem?, List<ListItem>)>[(null, [])];
  for (final i in items) {
    if (i.isSection) {
      out.add((i, []));
    } else {
      out.last.$2.add(i);
    }
  }
  return out;
}

/// What a [CollectionField] holds. The kind is an input hint, not a storage
/// format: every value is stored as text, so changing a field's kind never
/// loses what was written in it - a value that is not a number just shows as
/// written. See *Collections* in ROADMAP.md.
enum FieldKind {
  text('text', 'Text'),
  link('link', 'Link'),
  number('number', 'Number'),
  check('check', 'Checkbox');

  const FieldKind(this.id, this.label);

  /// What is stored in `kind`.
  final String id;
  final String label;

  /// Anything unknown - a kind a newer build added - reads as text, which is
  /// what every value is underneath.
  static FieldKind parse(String? id) => FieldKind.values.firstWhere(
        (k) => k.id == id,
        orElse: () => FieldKind.text,
      );

  /// Typed into rather than tapped. The entry form's Enter jumps between
  /// these and skips the rest.
  bool get typed => this != check;
}

/// A workspace's table of [CollectionEntry]s whose [CollectionField]s were
/// decided first - recipes (name, link), movies (title, year, seen).
class Collection implements SyncRow {
  @override
  final String uuid;
  final String workspaceUuid;
  final String name;
  final int sortOrder;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const Collection({
    required this.uuid,
    required this.workspaceUuid,
    required this.name,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  Collection copyWith({
    String? workspaceUuid,
    String? name,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
  }) =>
      Collection(
        uuid: uuid,
        workspaceUuid: workspaceUuid ?? this.workspaceUuid,
        name: name ?? this.name,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'workspace_uuid': workspaceUuid,
        'name': name,
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  /// Nullable-tolerant for the reason [CalendarFeed.fromMap] is.
  static Collection fromMap(Map<String, Object?> m) => Collection(
        uuid: m['uuid']! as String,
        workspaceUuid: (m['workspace_uuid'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// One column of a [Collection]. A row of its own rather than part of the
/// collection, so a rename on one device and a new field on another both
/// survive a merge.
class CollectionField implements SyncRow {
  @override
  final String uuid;
  final String collectionUuid;
  final String name;
  final FieldKind kind;

  /// Unused until choice fields exist. Carried so a row written by a build
  /// that has them is not stripped of them by one that does not.
  final String? options;

  final int sortOrder;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  const CollectionField({
    required this.uuid,
    required this.collectionUuid,
    required this.name,
    this.kind = FieldKind.text,
    this.options,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  CollectionField copyWith({
    String? name,
    FieldKind? kind,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
  }) =>
      CollectionField(
        uuid: uuid,
        collectionUuid: collectionUuid,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        options: options,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'collection_uuid': collectionUuid,
        'name': name,
        'kind': kind.id,
        'options': options,
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  static CollectionField fromMap(Map<String, Object?> m) => CollectionField(
        uuid: m['uuid']! as String,
        collectionUuid: (m['collection_uuid'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        kind: FieldKind.parse(m['kind'] as String?),
        options: m['options'] as String?,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// One row of a [Collection]: a value per field, keyed by the field's uuid so
/// renaming a field touches no entry. A removed field's value stays in [data]
/// and is simply not drawn.
///
/// Last-write-wins as a whole: the same entry edited in two different fields
/// on two offline devices keeps one edit. An entry is filled in one sitting,
/// the way a note body is; a row per cell would merge it at the price of a
/// table that is mostly bookkeeping.
class CollectionEntry implements SyncRow {
  @override
  final String uuid;
  final String collectionUuid;

  /// Field uuid to value. Every value is text; a ticked checkbox is
  /// [checked], an unticked one is absent.
  final Map<String, String> data;

  final int sortOrder;
  final String createdAt;
  @override
  final String updatedAt;
  @override
  final String? deletedAt;

  static const checked = '1';

  const CollectionEntry({
    required this.uuid,
    required this.collectionUuid,
    this.data = const {},
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  bool get isDeleted => deletedAt != null;

  String valueOf(String fieldUuid) => data[fieldUuid] ?? '';

  bool isChecked(String fieldUuid) => data[fieldUuid] == checked;

  CollectionEntry copyWith({
    Map<String, String>? data,
    String? collectionUuid,
    int? sortOrder,
    String? updatedAt,
    String? deletedAt,
  }) =>
      CollectionEntry(
        uuid: uuid,
        collectionUuid: collectionUuid ?? this.collectionUuid,
        data: data ?? this.data,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAt: createdAt,
        updatedAt: updatedAt ?? nowStamp(),
        deletedAt: deletedAt ?? this.deletedAt,
      );

  @override
  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'collection_uuid': collectionUuid,
        'data': jsonEncode(data),
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
      };

  /// A `data` that is not a JSON object - damaged, or written by something
  /// else - reads as empty rather than taking the whole view down with it.
  static Map<String, String> _decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return const {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const {};
      return {
        for (final e in m.entries)
          if (e.value != null) '${e.key}': '${e.value}',
      };
    } catch (_) {
      return const {};
    }
  }

  static CollectionEntry fromMap(Map<String, Object?> m) => CollectionEntry(
        uuid: m['uuid']! as String,
        collectionUuid: (m['collection_uuid'] as String?) ?? '',
        data: _decode(m['data']),
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        createdAt: (m['created_at'] as String?) ?? m['updated_at']! as String,
        updatedAt: m['updated_at']! as String,
        deletedAt: m['deleted_at'] as String?,
      );
}

/// [t] moved by the calendar distance from [from] to [to]: whole days, then
/// minutes on the clock. Day counts come from the two dates' midnights and are
/// rounded, because the day the clocks change is 23 or 25 hours long.
DateTime shiftWallClock(DateTime t, DateTime from, DateTime to) {
  final days =
      (DateTime(to.year, to.month, to.day)
                  .difference(DateTime(from.year, from.month, from.day))
                  .inHours /
              24)
          .round();
  final minutes = (to.hour * 60 + to.minute) - (from.hour * 60 + from.minute);
  return DateTime(
    t.year,
    t.month,
    t.day + days,
    t.hour,
    t.minute + minutes,
    t.second,
    t.millisecond,
  );
}
