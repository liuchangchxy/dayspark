import '../navigation/r9_view.dart';

/// Preference key for the saved start page. The key is kept for installs that
/// saved the old three-tab values (`action` / `calendar` / `todos`); values
/// written now are [R9View] names.
const defaultTabPrefKey = 'default_tab';

/// Maps a stored start-page value (including the retired `AppTab` names) to a
/// workspace view. Unknown or missing values mean Today.
R9View parseStartView(String? saved) => switch (saved) {
  'action' || 'today' => R9View.today,
  'todos' || 'todo' => R9View.todo,
  'calendar' => R9View.calendar,
  'me' => R9View.me,
  _ => R9View.today,
};
