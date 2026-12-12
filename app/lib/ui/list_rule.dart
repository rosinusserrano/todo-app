// What separates two rows of a list: a short bar that stops before both edges.
//
// Rows used to be tiles - each its own rounded, filled box with a gap between -
// which is the look of every stock productivity app and the thing that made
// this one read as one. A row is now just its content on the window's own
// colour, and the list is told apart by a hairline that does not reach the
// edges: enough to say where one item ends, not so much that each is fenced in.
// A row keeps a fill only when the fill *says* something (selected, overdue,
// in focus) - colour as information rather than as packaging.

import 'package:flutter/material.dart';

import '../theme.dart';

class ListRule extends StatelessWidget {
  const ListRule({super.key, this.inset = T.s4});

  /// How far the bar stops short of each edge.
  final double inset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: Container(height: 1, color: T.text.withValues(alpha: 0.08)),
  );
}

/// One row's slice of the plain rounded block ([T.card]) a run of rows sits
/// on, which replaced the rules in most lists (Marco, 2026-12-12: plain
/// rounded blocks, no borders). The [first] slice rounds the top corners,
/// the [last] the bottom ones and leaves [gap] under itself; a slice that is
/// both is a tile of its own.
class CardSlice extends StatelessWidget {
  const CardSlice({
    super.key,
    required this.child,
    this.first = true,
    this.last = true,
    this.gap = T.s2,
  });

  final Widget child;
  final bool first;
  final bool last;
  final double gap;

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(T.radius);
    return Padding(
      padding: EdgeInsets.only(bottom: last ? gap : 0),
      child: ClipRRect(
        borderRadius: BorderRadius.vertical(
          top: first ? r : Radius.zero,
          bottom: last ? r : Radius.zero,
        ),
        child: ColoredBox(color: T.card, child: child),
      ),
    );
  }
}
