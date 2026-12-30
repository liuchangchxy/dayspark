// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get preview => 'Preview';

  @override
  String get unsupportedLegacyRecurrence => 'This imported recurrence rule uses unsupported or invalid syntax and cannot be scheduled.';

  @override
  String get dateOnly => 'Date only';

  @override
  String get recurrenceRule => 'Repeat rule';

  @override
  String get appName => 'DaySpark';

  @override
  String get loadMore => 'Load More';

  @override
  String get myCalendars => 'My Calendars';

  @override
  String get allTags => 'All Tags';

  @override
  String get newCalendar => 'New Calendar';

  @override
  String get editCalendar => 'Edit Calendar';

  @override
  String get deleteCalendar => 'Delete Calendar';

  @override
  String get calendarName => 'Calendar Name';

  @override
  String get cannotDeleteOnlyCalendar => 'Cannot delete the only calendar';

  @override
  String get calendar => 'Calendar';

  @override
  String get calendarsShown => 'Calendars shown';

  @override
  String get todos => 'Tasks';

  @override
  String get settings => 'Settings';

  @override
  String get search => 'Search';

  @override
  String get newEvent => 'New Event';

  @override
  String get newTodo => 'New Task';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get remove => 'Remove';

  @override
  String get create => 'Create';

  @override
  String get title => 'Title';

  @override
  String get description => 'Description';

  @override
  String get location => 'Location';

  @override
  String get startDate => 'Repeat starts';

  @override
  String get endDate => 'Ends at';

  @override
  String get dueDate => 'Due date';

  @override
  String get dueTime => 'Time';

  @override
  String get allDay => 'All day';

  @override
  String overdueDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days late',
      one: '1 day late',
    );
    return '$_temp0';
  }

  @override
  String get priority => 'Priority';

  @override
  String get priorityNone => 'None';

  @override
  String get priorityLow => 'Low';

  @override
  String get priorityMedium => 'Medium';

  @override
  String get priorityHigh => 'High';

  @override
  String get tags => 'Tags';

  @override
  String tagRemoved(String name) {
    return 'Removed tag “$name”';
  }

  @override
  String get deleteTag => 'Delete Tag';

  @override
  String get tagName => 'Tag name';

  @override
  String get noTags => 'No tags yet';

  @override
  String get dayView => 'Day view';

  @override
  String get plannedExecution => 'Planned';

  @override
  String get addTag => 'Add tag';

  @override
  String get aiConfig => 'AI Configuration';

  @override
  String get aiAssistant => 'AI Assistant';

  @override
  String get apiKey => 'API Key';

  @override
  String get baseUrl => 'Base URL';

  @override
  String get model => 'Model';

  @override
  String get notifications => 'Notifications';

  @override
  String get appearance => 'Appearance';

  @override
  String get theme => 'Theme';

  @override
  String get themeSystem => 'System Default';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get about => 'About';

  @override
  String get noResults => 'No results';

  @override
  String get noCalendar => 'No calendar available. Add one in Settings.';

  @override
  String get today => 'Today';

  @override
  String get day => 'Day';

  @override
  String get week => 'Week';

  @override
  String get month => 'Month';

  @override
  String get overdue => 'Overdue';

  @override
  String get tomorrow => 'Tomorrow';

  @override
  String get notSet => 'Not set';

  @override
  String get events => 'Events';

  @override
  String get upcoming => 'Upcoming';

  @override
  String get quickAdd => 'Quick add';

  @override
  String durationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get shown => 'Shown';

  @override
  String get hidden => 'Hidden';

  @override
  String get widgetNoPlans => 'No plans for today';

  @override
  String get widgetAll => 'All';

  @override
  String get widgetNoTodos => 'No tasks';

  @override
  String get widgetAllTodosDone => 'Today\'s tasks are done';

  @override
  String get widgetAllPlansDone => 'Today\'s plans are done';

  @override
  String get widgetLater => 'Later';

  @override
  String get widgetDueToday => 'To do today';

  @override
  String get widgetSelectedDayEmpty => 'Nothing on this day';

  @override
  String get widgetCompletedCountTemplate => '%n completed';

  @override
  String get widgetMoreCountTemplate => '%n more';

  @override
  String get widgetOverdueCountTemplate => '%n overdue';

  @override
  String get widgetBackToMonth => 'Month';

  @override
  String get widgetOpenToUpdate => 'Open DaySpark to update';

  @override
  String get widgetStale => 'Data needs updating';

  @override
  String get widgetAddTodo => '+ Task';

  @override
  String get widgetAddEvent => '+ Event';

  @override
  String get widgetQuickAddHint => 'Add a task';

  @override
  String get widgetSaveFailed => 'Save failed. Please try again.';

  @override
  String get export => 'Export';

  @override
  String get restore => 'Restore';

  @override
  String get restoreBackup => 'Restore DaySpark backup';

  @override
  String get restoreInvalidFile => 'That file isn\'t a valid DaySpark backup';

  @override
  String backupExportedAt(String date) {
    return 'Exported $date';
  }

  @override
  String get duplicates => 'Duplicates';

  @override
  String get failedRows => 'Failed';

  @override
  String get importedRows => 'Imported';

  @override
  String get restoreFailed => 'Restore failed';

  @override
  String get import => 'Import';

  @override
  String get attachments => 'Attachments';

  @override
  String get add => 'Add';

  @override
  String exportedTo(String path) {
    return 'Exported to $path';
  }

  @override
  String get exportFailed => 'Export failed';

  @override
  String get noCalendarToImport => 'No calendar found to import into';

  @override
  String get importFailed => 'Import failed';

  @override
  String get error => 'Something went wrong. Please try again.';

  @override
  String get endBeforeStart => 'End time must be after start time';

  @override
  String get retry => 'Retry';

  @override
  String get scheduleTime => 'Schedule time';

  @override
  String get apply => 'Apply';

  @override
  String get noAttachments => 'No attachments';

  @override
  String get completed => 'Completed';

  @override
  String get dayAfterTomorrow => 'Day after';

  @override
  String get nextWeek => 'Next week';

  @override
  String get thisWeekend => 'This weekend';

  @override
  String get timeLabel => 'Time';

  @override
  String get custom => 'Custom';

  @override
  String get skip => 'Skip';

  @override
  String get ok => 'OK';

  @override
  String get inbox => 'Unplanned';

  @override
  String get trash => 'Trash';

  @override
  String get emptyTrash => 'Empty Trash';

  @override
  String get permanentDelete => 'Delete Permanently';

  @override
  String get moveToTrash => 'Move to Trash';

  @override
  String get confirmPermanentDelete => 'Permanently delete? This cannot be undone.';

  @override
  String get confirmEmptyTrash => 'Permanently delete all items in trash?';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get checkUpdate => 'Check for Updates';

  @override
  String get upToDate => 'Already up to date';

  @override
  String get currentVersion => 'Current version';

  @override
  String get customProvider => 'Custom';

  @override
  String get detectModels => 'Detect Models';

  @override
  String get noModelsFound => 'No models found';

  @override
  String get data => 'Data';

  @override
  String get undo => 'Undo';

  @override
  String get deleted => 'Deleted';

  @override
  String deletedOn(String date) {
    return 'Deleted on $date';
  }

  @override
  String get markComplete => 'Mark Complete';

  @override
  String get snooze => 'Snooze';

  @override
  String get snoozeOneHour => 'Snooze 1h';

  @override
  String get reminderChannelDescription => 'Notifications for calendar events and to-dos';

  @override
  String get feedback => 'Feedback';

  @override
  String get feedbackHint => 'Describe your feedback or bug report...';

  @override
  String get feedbackCopied => 'Feedback copied to clipboard';

  @override
  String get schedule => 'Schedule';

  @override
  String get eventReminder => 'Event Reminder';

  @override
  String get todoReminder => 'Task Reminder';

  @override
  String get snoozedReminder => 'Snoozed reminder';

  @override
  String get eventStartingSoon => 'Event starting soon';

  @override
  String get alarmStopButton => 'Stop';

  @override
  String get taskDueSoon => 'Task due soon';

  @override
  String get openAttachment => 'Open attachment';

  @override
  String get attachmentLocalOnly => 'Not uploaded';

  @override
  String get attachmentUnavailable => 'This attachment is not available on this device yet';

  @override
  String get editTag => 'Edit Tag';

  @override
  String get notificationPermission => 'Notification permission';

  @override
  String get systemAlarm => 'System Alarm';

  @override
  String get systemAlarmDesc => 'Play alarm sound for reminders';

  @override
  String get exactAlarmTitle => 'Exact alarm permission';

  @override
  String get exactAlarmDesc => 'Grant it so reminders fire at the exact time';

  @override
  String get aiParse => 'AI parse';

  @override
  String get language => 'Language';

  @override
  String get languageSystem => 'Follow System';

  @override
  String get languageZh => 'Chinese';

  @override
  String get languageEn => 'English';

  @override
  String get reminders => 'Reminders';

  @override
  String reminderBeforeMinutes(int count) {
    return '$count min before';
  }

  @override
  String reminderBeforeHours(int count) {
    return '$count hr before';
  }

  @override
  String reminderBeforeDays(int count) {
    return '$count day before';
  }

  @override
  String get addReminder => 'Add Reminder';

  @override
  String get noReminders => 'No reminders set';

  @override
  String get reminderTriggerTime => 'Reminder Time';

  @override
  String get reminder => 'Reminder';

  @override
  String get subtasks => 'Subtasks';

  @override
  String get addSubtask => 'Add subtask';

  @override
  String get noSubtasks => 'No subtasks';

  @override
  String get subtaskHint => 'Subtask text';

  @override
  String rateLimited(String repo) {
    return 'Rate limited. Visit github.com/$repo/releases to check manually.';
  }

  @override
  String updateCheckFailed(String repo) {
    return 'Update check failed. Visit github.com/$repo/releases.';
  }

  @override
  String get markIncomplete => 'Mark incomplete';

  @override
  String get account => 'Sync';

  @override
  String get serverUrl => 'Sync server';

  @override
  String get email => 'Email';

  @override
  String get password => 'Password';

  @override
  String get passwordRequired => 'Please enter a password';

  @override
  String get passwordTooShort => 'Password must be at least 8 characters';

  @override
  String get login => 'Login';

  @override
  String get register => 'Create server user';

  @override
  String get logout => 'Logout';

  @override
  String get invalidCredentials => 'Invalid email or password';

  @override
  String get authFailed => 'Sign-in failed. Check the server address and try again.';

  @override
  String get syncNow => 'Sync now';

  @override
  String get syncing => 'Syncing...';

  @override
  String get syncPhaseError => 'Sync error';

  @override
  String get signInAgain => 'Sign in again';

  @override
  String get reauthBody => 'Your changes are saved on this device. Sign in again to keep syncing.';

  @override
  String get synced => 'Synced';

  @override
  String get syncStatusLabel => 'Sync status';

  @override
  String get syncOfflinePending => 'Offline — changes saved locally';

  @override
  String get syncActionRequired => 'Action required — sign in again';

  @override
  String get syncActionRejected => 'Action required';

  @override
  String get lastSyncLabel => 'Last Sync';

  @override
  String get neverSynced => 'Never';

  @override
  String syncRejected(String codes) {
    return 'Rejected: $codes';
  }

  @override
  String get sixThings => 'Six Things';

  @override
  String get sixThingsDesc => 'Cap today\'s list at six items with a More fold';

  @override
  String moreItems(int count) {
    return 'More ($count)';
  }

  @override
  String get hideCompleted => 'Hide completed';

  @override
  String get searchEmptyTitle => 'Search your calendar';

  @override
  String get trashEmptyHint => 'Deleted events and tasks wait here until you remove them.';

  @override
  String get tagEmptyHint => 'Tags group your tasks so you can filter by area.';

  @override
  String get devicesEmpty => 'No devices have reported in yet.';

  @override
  String deviceLastSeen(String time) {
    return 'Last active $time';
  }

  @override
  String get devicesLoadFailed => 'Couldn\'t load the device list';

  @override
  String get taskAllocations => 'Scheduled time';

  @override
  String get action => 'Today';

  @override
  String unplannedCount(int count) {
    return '$count unplanned';
  }

  @override
  String get todayTimeline => 'Today\'s Schedule';

  @override
  String get missed => 'Missed';

  @override
  String missedTimes(int count) {
    return 'Missed $count times';
  }

  @override
  String get actionNow => 'Now';

  @override
  String get edit => 'Edit';

  @override
  String get done => 'Done';

  @override
  String get close => 'Close';

  @override
  String get deadline => 'Deadline';

  @override
  String get execution => 'Execution';

  @override
  String get repeat => 'Repeat';

  @override
  String get repeatNever => 'Does not repeat';

  @override
  String get repeatDaily => 'Every day';

  @override
  String get repeatWeekly => 'Every week';

  @override
  String get repeatMonthly => 'Every month';

  @override
  String get repeatYearly => 'Every year';

  @override
  String get startTime => 'Start';

  @override
  String get endTime => 'End';

  @override
  String get discardChanges => 'Discard changes?';

  @override
  String get keepEditing => 'Keep editing';

  @override
  String get discard => 'Discard';

  @override
  String get removeAttachment => 'Remove attachment';

  @override
  String get removeSubtask => 'Remove subtask';

  @override
  String get duration => 'Duration';

  @override
  String get searchFailed => 'Search failed. Please try again.';

  @override
  String get deadlineRow => 'Deadline';

  @override
  String calendarHasContents(int events, int todos) {
    return 'This calendar holds $events events and $todos tasks.';
  }

  @override
  String get moveContentsTo => 'Move them to';

  @override
  String get deleteCalendarAndContents => 'Delete them with the calendar';

  @override
  String get nothingToExport => 'Nothing to export yet';

  @override
  String get accountLoadFailed => 'Couldn\'t load your account.';

  @override
  String get copyFeedback => 'Copy feedback';

  @override
  String get couldNotOpenLink => 'Couldn\'t open that link.';

  @override
  String get deleteThisOccurrence => 'This occurrence only';

  @override
  String get deleteWholeSeries => 'The whole series';

  @override
  String repeatUntil(String date) {
    return 'until $date';
  }

  @override
  String get tagNameRequired => 'Tag name is required.';

  @override
  String tagNameTooLong(int count) {
    return 'Tag names can be at most $count characters.';
  }

  @override
  String tagDeleteBody(String name) {
    return 'Remove the tag \"$name\"? It will be removed from every task that uses it.';
  }

  @override
  String get calendarNameRequired => 'Calendar name is required.';

  @override
  String get importIcs => 'Import .ics';

  @override
  String get exportIcs => 'Export .ics';

  @override
  String get notes => 'Notes';

  @override
  String get notesHint => 'Add notes';

  @override
  String get byDate => 'By date';

  @override
  String get showCompleted => 'Show completed';

  @override
  String get clearFilters => 'Clear';

  @override
  String get allLabel => 'All';

  @override
  String get other => 'Other';

  @override
  String get setDefaultCalendar => 'Set as default calendar';

  @override
  String get notificationsPlatformDefault => 'This platform uses the system notification settings; there are no extra in-app options.';

  @override
  String get general => 'General';

  @override
  String get accountAndSync => 'Sync';

  @override
  String get allDayLabel => 'All day';

  @override
  String get moreActions => 'More';

  @override
  String get nextDay => 'Next day';

  @override
  String get trayShowWindow => 'Show DaySpark';

  @override
  String get trayQuickCapture => 'Quick capture';

  @override
  String get trayAddDesktopWidget => 'Add desktop widget';

  @override
  String get trayQuit => 'Quit';
}
