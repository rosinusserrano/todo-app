// Every overdue task in one place (Marco, 2026-11-28), reached from home: the
// strip above the squares, or the Overdue row in the submenu of the dock's
// Home row. Overdue is what overdue.dart counts - a reminder gone off and
// still open, or a task left on its list past its workspace's automatic
// overdue - and the counts tell you *where*; this is where you go to get rid
// of them in one sitting rather than a tour of workspaces.
//
// Grouped by list, the list holding the longest-overdue task first, each
// group under its workspace's name in its colour (a project as
// "Workspace › Project"); the heading goes to that list. The rows are the
// list's own [TaskRow], built by the shell, so ticking, the reminder menu,
// moving and the swipe all work here exactly as they do there - and a row
// leaves this list the moment it stops being overdue.
//
// A shelf whose review is due is overdue too (Marco, 2026-12-14): a
// "Review" row at the top of its list's section, which opens that shelf's
// review, and leaves once the review is finished.

import 'package:flutter/material.dart';

import '../sync/models.dart';
import '../theme.dart';
import 'panel_header.dart';
import 'task_row.dart' show describeAge;

/// How a list is named and coloured in a group heading.
typedef OverdueList = ({String name, Color color});

class OverdueView extends StatelessWidget {
  const OverdueView({
    super.key,
    required this.tasks,
    this.reviews = const [],
    this.onReview,
    required this.listOf,
    required this.onOpenList,
    required this.buildRow,
    this.onBack,
  });

  /// Longest overdue first ([AppState.overdueTasks]).
  final List<Task> tasks;

  /// Shelves whose review is due ([AppState.overdueReviews]).
  final List<ParkedGroup> reviews;

  /// Opens [ParkedGroup]'s review.
  final ValueChanged<ParkedGroup>? onReview;

  /// The heading for a list uuid, or null for one that is gone - its tasks
  /// are then under "Elsewhere".
  final OverdueList? Function(String listUuid) listOf;

  final ValueChanged<String> onOpenList;

  /// The row for [task], drawn in [accent]; [divider] as on the list.
  final Widget Function(Task task, Color accent, bool divider) buildRow;

  /// Back to home.
  final VoidCallback? onBack;

  /// [tasks] by list, in order of each list's first (longest-overdue) task,
  /// then the lists that only have a review due.
  static List<(String, List<Task>)> grouped(
    List<Task> tasks, [
    List<ParkedGroup> reviews = const [],
  ]) {
    final by = <String, List<Task>>{};
    for (final t in tasks) {
      by.putIfAbsent(t.workspaceUuid, () => []).add(t);
    }
    for (final g in reviews) {
      by.putIfAbsent(g.workspaceUuid, () => []);
    }
    return [for (final e in by.entries) (e.key, e.value)];
  }

  @override
  Widget build(BuildContext context) {
    final groups = grouped(tasks, reviews);
    final total = tasks.length + reviews.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelHeader(
          title: 'Overdue',
          count: total == 0 ? null : total,
          onBack: onBack,
          backTooltip: 'Back to home (Esc)',
        ),
        Expanded(
          child: total == 0
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(T.s4, T.s2, T.s4, T.s4),
                  child: Text(
                    'Nothing overdue.',
                    style: TextStyle(
                      fontSize: T.fsLabel,
                      color: T.muted,
                      height: 1.4,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(T.s2, 0, T.s2, T.s4),
                  children: [
                    for (final (i, (uuid, rows)) in groups.indexed) ...[
                      _Heading(
                        list: listOf(uuid),
                        count:
                            rows.length +
                            reviews
                                .where((g) => g.workspaceUuid == uuid)
                                .length,
                        first: i == 0,
                        onOpen: listOf(uuid) == null
                            ? null
                            : () => onOpenList(uuid),
                      ),
                      // A section's rows on one card, as on the list.
                      ClipRRect(
                        borderRadius: BorderRadius.circular(T.radius),
                        child: ColoredBox(
                          color: T.card,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final g in reviews)
                                if (g.workspaceUuid == uuid)
                                  _ReviewRow(
                                    group: g,
                                    onTap: onReview == null
                                        ? null
                                        : () => onReview!(g),
                                  ),
                              for (final t in rows)
                                buildRow(
                                  t,
                                  listOf(uuid)?.color ?? T.muted,
                                  false,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.list,
    required this.count,
    required this.first,
    required this.onOpen,
  });

  final OverdueList? list;
  final int count;
  final bool first;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final color = list?.color ?? T.muted;
    final name = list?.name ?? 'Elsewhere';
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : T.s3, bottom: T.s1),
      child: Tooltip(
        message: onOpen == null ? '' : 'Go to $name',
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(T.radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: T.s2, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: T.s2),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T.headline(size: T.fsHead, color: T.text),
                  ),
                ),
                const SizedBox(width: T.s2),
                Text(
                  '$count',
                  style: const TextStyle(
                    fontFamily: T.fontMono,
                    fontSize: T.fsBody,
                    color: T.muted,
                  ),
                ),
                const Spacer(),
                if (onOpen != null)
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: T.muted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way into [OverdueView] from home: a strip above the squares, warn
/// while anything is overdue, quiet when nothing is - always there, so the
/// list is somewhere you can find before you need it.
class OverdueStrip extends StatelessWidget {
  const OverdueStrip({super.key, required this.count, required this.onOpen});

  final int count;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final any = count > 0;
    final ink = any ? T.inkOn(T.warn) : T.muted;
    return Semantics(
      button: true,
      label: any ? '$count overdue' : 'Nothing overdue',
      child: Material(
        color: any ? T.warn : T.surface,
        borderRadius: BorderRadius.circular(T.radius),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(T.radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: T.s3,
              vertical: T.s3,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (any) ...[
                  Text(
                    '$count',
                    style: T.headline(size: T.fsTitle, color: ink),
                  ),
                  const SizedBox(width: T.s2),
                ],
                Expanded(
                  child: Text(
                    any ? 'overdue' : 'Nothing overdue',
                    style: TextStyle(
                      fontSize: T.fsBody,
                      fontWeight: any ? T.wMedium : T.wNormal,
                      color: ink,
                    ),
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, size: 18, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A shelf whose review is due, as a row of its list's section: the shelf's
/// name, how long the review has waited, and the overdue bar a task row has.
class _ReviewRow extends StatefulWidget {
  const _ReviewRow({required this.group, required this.onTap});

  final ParkedGroup group;
  final VoidCallback? onTap;

  @override
  State<_ReviewRow> createState() => _ReviewRowState();
}

class _ReviewRowState extends State<_ReviewRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final age = describeAge(widget.group.reviewRemindAt);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Stack(
          children: [
            Container(
              color: _hovered ? T.surface : T.warn.withValues(alpha: 0.07),
              padding: const EdgeInsets.symmetric(
                horizontal: T.s2,
                vertical: T.s2 + 2,
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    child: Icon(Icons.inbox_rounded, size: 15, color: T.warn),
                  ),
                  const SizedBox(width: T.s3),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(
                            text: 'Review ',
                            style: TextStyle(color: T.muted),
                          ),
                          TextSpan(text: widget.group.title),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: T.fsBody,
                        color: T.text,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (age.isNotEmpty) ...[
                    const SizedBox(width: T.s2),
                    Text(age, style: T.number(color: T.warn)),
                  ],
                  const SizedBox(width: T.s1),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 14,
                    color: T.muted,
                  ),
                ],
              ),
            ),
            const Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: T.warn),
            ),
          ],
        ),
      ),
    );
  }
}
