// What changed, shown once after an update.
//
// The notes are written for the person using the app, not for whoever reads
// the code - FEATURES.md's changelog is the long record; this is the three
// sentences somebody reads on the way back into their list. Each deploy adds
// an entry at the TOP of [kReleaseNotes] with a new [ReleaseNote.id], and that
// new id is the whole of how a device knows it has not shown it yet.
//
// An id rather than the app's version, because the web app is redeployed far
// more often than the version moves: every round published to the server is
// the same 0.29.0 until a release is cut, and each one is still an update to
// the person reloading the page.
//
// Which notes a device has seen is device-local (`whats-new:seen` in
// settings, see AppState.checkWhatsNew): the box is about this screen having
// changed, and every device changes on its own update.

import 'package:flutter/material.dart';

import 'layout.dart';
import 'theme.dart';
import 'ui/form_sheet.dart';

class ReleaseNote {
  const ReleaseNote({
    required this.id,
    required this.title,
    required this.points,
  });

  /// Unique and never reused; the date it was published, with a suffix if
  /// there is ever a second one that day.
  final String id;
  final String title;
  final List<String> points;
}

/// Newest first.
const kReleaseNotes = <ReleaseNote>[
  ReleaseNote(
    id: '2026-12-14b',
    title: 'Timed notifications',
    points: [
      '＋ → Notify me: write what and when ("call Anna tomorrow 9:00") and '
          'get a notification then - once, or repeating with ↻.',
      'Home lists the ones still to come; tap one to change it.',
    ],
  ),
  ReleaseNote(
    id: '2026-12-14',
    title: 'Reviews are overdue too',
    points: [
      'A shelf that is due for review now counts as overdue, and is in the '
          'overdue list - tap it to start the review.',
    ],
  ),
  ReleaseNote(
    id: '2026-12-12',
    title: 'A new look',
    points: [
      'New fonts, calmer colours, and lists on plain rounded cards.',
      'Only overdue tasks, tasks left too long and a big pile of thoughts '
          'are loud now; everything else is quiet.',
      'The explanation lines are gone.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-28',
    title: 'Every overdue task in one list',
    points: [
      'Home has a new strip above the workspaces: tap it to see every overdue '
          'task from every workspace in one list, and deal with them there.',
      'In the workspace menu, Home now has a ▸ with Overview and Overdue, and '
          'a gear at its left end that opens Settings.',
      'Select several thoughts and the new copy button puts them on the '
          'clipboard as a Markdown list.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-26b',
    title: 'Editing a workspace is easier to reach',
    points: [
      'In the workspace menu the pencil is now at the left end of each row.',
      'The menu of views opens only when you rest on the ▸ at the right end, '
          'so it no longer pops up over the pencil.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-26',
    title: 'Automatic overdue',
    points: [
      'Edit a workspace to pick how long a task may sit on its list - 3 days '
          'up to 3 months. It is off until you choose.',
      'After that the task counts as overdue: it blinks on the list with its '
          'age, and the workspace button blinks too.',
      'Finish it, park it, delete it, or give it a reminder for later to make '
          'it stop.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-25',
    title: 'Double-click a note',
    points: [
      'Reading a note, double-click anywhere in it to start editing.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-24b',
    title: 'Overdue tasks blink',
    points: [
      'When a task\'s reminder has gone off and it is still not done, the '
          'workspace button in the bar blinks - from any workspace.',
      'Open its menu to see where: the workspace has a blinking dot with the '
          'count. Home shows it on the square too, and projects on their row.',
      'It stops once you tick the task or clear or move its reminder.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-24',
    title: 'Swipe a task',
    points: [
      'On your phone, swipe a task left to delete it, or right to park it. '
          'It has to go about a third of the way across - it turns solid '
          'when letting go will count.',
      'Parking or moving now shows your workspaces first. Hover over one '
          '(or tap it) to see its list and shelves next to it.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-20b',
    title: 'A timer, and two smaller things',
    points: [
      'More → Timer: type "1h for checking mails" and press Enter. Leave it '
          'and a little clock in the corner of More shows what is left; when '
          'it is up, the app comes back to tell you.',
      'Reviewing a shelf: N is Do it now, D is Done, Del is Drop, as well as '
          'Enter for Keep.',
      'A calendar block with nothing planned in it: its tile now takes you '
          'to its workspace, and stays out of the way while you are there.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-20',
    title: 'Home, whenever you want it',
    points: [
      'The workspace menu in the dock now starts with Home: every workspace '
          'as its coloured square, from wherever you are.',
      'While you are there the dock says Home. On a keyboard, H gets you '
          'there too.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-11',
    title: 'Finished checklists can come back',
    points: [
      'Checklist → Archived lists: Reopen makes a finished list the list '
          'again, ticks as they were. The one you had open goes to the '
          'archive in its place.',
    ],
  ),
  ReleaseNote(
    id: '2026-11-09',
    title: 'Four more from your shelf',
    points: [
      'With no checklist open, the app now starts on your workspaces as '
          'coloured squares, with their projects inside. Tap one to go in.',
      'Move a collection to another workspace or project: the arrow in its '
          'header, or long-press it in the list.',
      'While a checklist is open, a task (or a selection) can be copied onto '
          'it.',
      'Settings → Server traffic shows who has been syncing, and how much, '
          'day by day.',
      'Ctrl+Alt+H from a minimised window (or the tray): once the thought '
          'is written, the window goes back where it was.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-30',
    title: 'Two more from your shelf, and API tokens',
    points: [
      'Settings → API tokens: let a script on another machine send you '
          'notifications, thoughts and todos. How: API.md in the repo.',
      'Double-click a thought to rewrite it. Enter keeps it, Esc puts it back.',
      'Reviewing a shelf shows each task in the middle of the pane.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-25',
    title: 'Writing a thought on the phone',
    points: [
      'Tap anywhere in the thought pane to bring the keyboard up - not just '
          'the first line.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-23',
    title: 'Five more from your shelf',
    points: [
      'Ctrl+E while reading a note edits it.',
      'The ＋ on a shelf adds to it without opening it.',
      'Hold a calendar block to move it, edit mode or not - with the mouse '
          'too.',
      'A close refused for waiting thoughts now shows you the thoughts, and '
          'says so.',
      'On Windows, reminders are Windows notifications. Click one to land on '
          'the task.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-21-2',
    title: 'From your shelf',
    points: [
      'Notes are written in a fixed-width font, lists carry on when you press '
          'Enter, Tab goes from the title to the text, and Ctrl+F finds and '
          'replaces. The ▥ beside the title shows the note rendered next to '
          'it.',
      'Hover a note in the list for Read and Edit. Settings has code editor '
          'keys for notes, Ctrl+D and friends, if you want them.',
      'The shopping list is the Checklist now, and it has sections: type '
          '"Rewe" and press ▤ in Edit. Ctrl+Enter leaves Edit.',
      'A shelf reminds you at nine on the morning its review is due, and a '
          'shelved task opens for editing when you tap it.',
      'Adding a thought from anywhere no longer drops you on the Checklist '
          'afterwards; you land back where you were.',
      'Ctrl+E, N and Esc no longer stop working after you click away from a '
          'text field.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-21',
    title: 'One day of a repeating event',
    points: [
      'Editing, deleting or dragging a block that repeats now asks: only '
          'this one, or the whole series. Move this Tuesday\'s stand-up, or '
          'skip it, and every other one stays put.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-20-5',
    title: 'Reminders on thoughts',
    points: [
      'Write the time into a thought - "keys when leaving in 10 minutes" - '
          'and it reminds you then. The bell beside the mic picks a time '
          'instead.',
      'In the pile, a thought with a reminder says when, and its bell '
          'changes or clears it.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-20-4',
    title: 'A new account starts empty',
    points: [
      'No "Tasks" workspace is made for you any more: a new account opens on '
          'a short guide to what is where, and a button to make the first '
          'workspace.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-20-3',
    title: 'No edge under the clock',
    points: [
      "The background now fades from the colour of the iPhone's bar at the "
          "top into the workspace's colour, so the two meet without a line.",
    ],
  ),
  ReleaseNote(
    id: '2026-10-20-2',
    title: 'No edge under the clock',
    points: [
      "The strip round the iPhone's clock now fades into the workspace's "
          'colour instead of stopping at a line.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-20',
    title: 'The bar round the clock, again',
    points: [
      "The strip round the iPhone's clock should now really be the app's "
          'colour, tinted like the rest of the window.',
      'The web app is a shade darker.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-19-3',
    title: 'A new note from the middle button',
    points: [
      "Notes in the middle button's menu has a ＋ too: a new note for the "
          "workspace or project you're in.",
    ],
  ),
  ReleaseNote(
    id: '2026-10-19-2',
    title: 'The bar round the clock',
    points: [
      "On an iPhone's home screen, the strip round the clock and the camera "
          "is now the app's own colour instead of white.",
      'iOS only picks this up for a fresh icon: remove Todo from the home '
          'screen and add it again from Safari (Share → Add to Home Screen).',
    ],
  ),
  ReleaseNote(
    id: '2026-10-19',
    title: 'A new note from the menu',
    points: [
      'In the workspace menu, rest on a workspace and then on Notes: the ＋ '
          'at its end opens a blank note there, ready to type.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-18-3',
    title: 'Projects',
    points: [
      'A project is a list of its own inside a workspace, with its own '
          'notes, shelves and history. It sits in the list as a coloured '
          'block; tap it to open it.',
      'Make one with the folder button in the add card, or turn a task into '
          'one from its menu.',
      "A project isn't ticked off, it's archived: Settings → Archived "
          'projects keeps it to look at or bring back.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-18-2',
    title: 'Notes in focus',
    points: [
      'The bar at the bottom stays while you read a note, and gets out of '
          'the way while you write one or the keyboard is up.',
      'The ⛶ beside a note leaves only its title and text on screen; tap it '
          'again to come back.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-18',
    title: 'The bar, again',
    points: [
      'A tap on the workspace goes to its tasks, on the view to the top of '
          'that view (from a collection back to Collections), on More opens '
          'its menu, and on ＋ opens the add card.',
      'Menus open when you hold a part or hover over it, so a tap no longer '
          'flashes one.',
      'Recording a second voice note asks before it replaces the first.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-17',
    title: 'Voice notes',
    points: [
      'The 🎙 in the thought pane now records what you say instead of '
          'typing it out. Listen back before saving, or save it with nothing '
          'typed.',
      'A thought with a recording has a ▶ on every device, and keeps it '
          'when it becomes a task.',
      'A short tap on the workspace or the view in the bar goes back to '
          'the tasks. Hold a part for a moment to keep its menu open.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-16-2',
    title: 'From your wishlist',
    points: [
      'Clicking the workspace in the bar goes to its tasks instead of the '
          'add field.',
      'The workspace menu has each workspace\'s views (Tasks, Notes, '
          'Parked…) beside it: rest on a workspace, or hold it with a finger.',
      'Double-click a calendar event to edit it.',
      'Web links in a task show the page\'s title instead of the address.',
      'In the browser, the thought pane has a 🎙: tap it and speak.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-16',
    title: 'A new way to add a task',
    points: [
      '"Add a task" now opens a card in the middle of the screen, with '
          'buttons for priority, a reminder, the workspace, and ⤢ for the '
          'full editor.',
      'Enter adds the task and closes the card, Ctrl+Enter adds it and '
          'stays open for the next one, Shift+Enter starts a new line.',
      'Type #workspace, a day or a time into the title and it is used as a '
          'setting: "call bank tomorrow 9:30 #Work" goes on Work as "call '
          'bank" with a reminder.',
      'Point at a highlighted #workspace to give it a shortcut: #MT for '
          '#Master thesis. Shortcuts are listed in the workspace\'s edit '
          'form.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-15-2',
    title: 'Ready to type, and your own window sizes',
    points: [
      'The thought pane opens with the cursor in it, and on a phone the '
          'keyboard comes up straight away.',
      'Windows app: arrange the window how you like it, rest the mouse on '
          'the □ beside Minimize and choose "Save this window…" to keep that '
          'size and place under a name. Full screen is there too.',
    ],
  ),
  ReleaseNote(
    id: '2026-10-15',
    title: 'Edit mode, and stretchable events',
    points: [
      'The calendar\'s ⚡ is now ✎ edit mode (Ctrl+E on a desktop). Blocks '
          'only move while it is on, so a stray drag cannot move a meeting.',
      'In edit mode, drag the top or bottom edge of an event to make it '
          'longer or shorter. It snaps to quarter hours.',
      'The red line for "now" is drawn over the events instead of under '
          'them.',
      'On a desktop, a new thought always opens the thought pane: Enter '
          'saves, Ctrl+Enter saves and starts another, Shift+Enter is a new '
          'line.',
      'Clicking the workspace on the dock opens the add field. Swiping '
          'sideways on the list walks Tasks, Notes, Collections, Parked and '
          'History.',
      'Windows app: arrange the window how you like it, rest the mouse on '
          'the □ beside Minimize and choose "Save this window…" to keep that '
          'size and place under a name. One click puts it back.',
      'And this box: it shows once after every update.',
    ],
  ),
];

/// At most this many entries at once. A device that has been away for a
/// dozen updates wants the gist of the latest, not a scroll through all of
/// them.
const kMaxNotesShown = 3;

/// The notes newer than [seen], newest first. All of them (capped) when
/// [seen] is not in the list at all - an id that has gone means a note that
/// was dropped, and everything still listed is newer than whatever it was.
List<ReleaseNote> notesSince(
  String? seen, [
  List<ReleaseNote> notes = kReleaseNotes,
]) {
  return notes.takeWhile((n) => n.id != seen).take(kMaxNotesShown).toList();
}

/// The box. Resolves when it is closed, however it was closed.
Future<void> showWhatsNew(
  BuildContext context, {
  required List<ReleaseNote> notes,
  required Color accent,
}) {
  return showFormSheet<void>(
    context,
    builder: (context, layout) => FormSheet(
      accent: accent,
      layout: layout,
      title: "What's new",
      onClose: () => Navigator.of(context).pop(),
      actions: [
        FormSheet.saveButton(
          touch: layout.touch,
          accent: accent,
          label: 'Got it',
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final note in notes) _Note(note: note, layout: layout),
          ],
        ),
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.note, required this.layout});

  final ReleaseNote note;
  final Layout layout;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: T.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            note.title,
            style: const TextStyle(
              fontSize: T.fsBody,
              fontWeight: T.wMedium,
              color: T.text,
            ),
          ),
          const SizedBox(height: T.s2),
          for (final p in note.points)
            Padding(
              padding: const EdgeInsets.only(bottom: T.s2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '•  ',
                    style: TextStyle(fontSize: T.fsBody, color: T.muted),
                  ),
                  Expanded(
                    child: Text(
                      p,
                      style: const TextStyle(
                        fontSize: T.fsBody,
                        height: 1.35,
                        color: T.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
