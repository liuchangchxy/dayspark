import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh')
  ];

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @unsupportedLegacyRecurrence.
  ///
  /// In en, this message translates to:
  /// **'This imported recurrence rule uses unsupported or invalid syntax and cannot be scheduled.'**
  String get unsupportedLegacyRecurrence;

  /// No description provided for @dateOnly.
  ///
  /// In en, this message translates to:
  /// **'Date only'**
  String get dateOnly;

  /// No description provided for @recurrenceRule.
  ///
  /// In en, this message translates to:
  /// **'Repeat rule'**
  String get recurrenceRule;

  /// No description provided for @appName.
  ///
  /// In en, this message translates to:
  /// **'DaySpark'**
  String get appName;

  /// No description provided for @loadMore.
  ///
  /// In en, this message translates to:
  /// **'Load More'**
  String get loadMore;

  /// No description provided for @myCalendars.
  ///
  /// In en, this message translates to:
  /// **'My Calendars'**
  String get myCalendars;

  /// No description provided for @allTags.
  ///
  /// In en, this message translates to:
  /// **'All Tags'**
  String get allTags;

  /// No description provided for @newCalendar.
  ///
  /// In en, this message translates to:
  /// **'New Calendar'**
  String get newCalendar;

  /// No description provided for @editCalendar.
  ///
  /// In en, this message translates to:
  /// **'Edit Calendar'**
  String get editCalendar;

  /// No description provided for @deleteCalendar.
  ///
  /// In en, this message translates to:
  /// **'Delete Calendar'**
  String get deleteCalendar;

  /// No description provided for @calendarName.
  ///
  /// In en, this message translates to:
  /// **'Calendar Name'**
  String get calendarName;

  /// No description provided for @cannotDeleteOnlyCalendar.
  ///
  /// In en, this message translates to:
  /// **'Cannot delete the only calendar'**
  String get cannotDeleteOnlyCalendar;

  /// No description provided for @calendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar'**
  String get calendar;

  /// No description provided for @calendarsShown.
  ///
  /// In en, this message translates to:
  /// **'Calendars shown'**
  String get calendarsShown;

  /// No description provided for @todos.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get todos;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @newEvent.
  ///
  /// In en, this message translates to:
  /// **'New Event'**
  String get newEvent;

  /// No description provided for @newTodo.
  ///
  /// In en, this message translates to:
  /// **'New Task'**
  String get newTodo;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @title.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get title;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @location.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// No description provided for @startDate.
  ///
  /// In en, this message translates to:
  /// **'Repeat starts'**
  String get startDate;

  /// No description provided for @endDate.
  ///
  /// In en, this message translates to:
  /// **'Ends at'**
  String get endDate;

  /// No description provided for @dueDate.
  ///
  /// In en, this message translates to:
  /// **'Due date'**
  String get dueDate;

  /// No description provided for @dueTime.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get dueTime;

  /// No description provided for @allDay.
  ///
  /// In en, this message translates to:
  /// **'All day'**
  String get allDay;

  /// No description provided for @overdueDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day late} other{{count} days late}}'**
  String overdueDays(int count);

  /// No description provided for @priority.
  ///
  /// In en, this message translates to:
  /// **'Priority'**
  String get priority;

  /// No description provided for @priorityNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get priorityNone;

  /// No description provided for @priorityLow.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get priorityLow;

  /// No description provided for @priorityMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get priorityMedium;

  /// No description provided for @priorityHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get priorityHigh;

  /// No description provided for @tags.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// No description provided for @tagRemoved.
  ///
  /// In en, this message translates to:
  /// **'Removed tag “{name}”'**
  String tagRemoved(String name);

  /// No description provided for @deleteTag.
  ///
  /// In en, this message translates to:
  /// **'Delete Tag'**
  String get deleteTag;

  /// No description provided for @tagName.
  ///
  /// In en, this message translates to:
  /// **'Tag name'**
  String get tagName;

  /// No description provided for @noTags.
  ///
  /// In en, this message translates to:
  /// **'No tags yet'**
  String get noTags;

  /// No description provided for @dayView.
  ///
  /// In en, this message translates to:
  /// **'Day view'**
  String get dayView;

  /// No description provided for @plannedExecution.
  ///
  /// In en, this message translates to:
  /// **'Planned'**
  String get plannedExecution;

  /// No description provided for @addTag.
  ///
  /// In en, this message translates to:
  /// **'Add tag'**
  String get addTag;

  /// No description provided for @aiConfig.
  ///
  /// In en, this message translates to:
  /// **'AI Configuration'**
  String get aiConfig;

  /// No description provided for @aiAssistant.
  ///
  /// In en, this message translates to:
  /// **'AI Assistant'**
  String get aiAssistant;

  /// No description provided for @apiKey.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get apiKey;

  /// No description provided for @baseUrl.
  ///
  /// In en, this message translates to:
  /// **'Base URL'**
  String get baseUrl;

  /// No description provided for @model.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get model;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System Default'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get noResults;

  /// No description provided for @noCalendar.
  ///
  /// In en, this message translates to:
  /// **'No calendar available. Add one in Settings.'**
  String get noCalendar;

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @day.
  ///
  /// In en, this message translates to:
  /// **'Day'**
  String get day;

  /// No description provided for @week.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get week;

  /// No description provided for @month.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get month;

  /// No description provided for @overdue.
  ///
  /// In en, this message translates to:
  /// **'Overdue'**
  String get overdue;

  /// No description provided for @tomorrow.
  ///
  /// In en, this message translates to:
  /// **'Tomorrow'**
  String get tomorrow;

  /// No description provided for @notSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get notSet;

  /// No description provided for @events.
  ///
  /// In en, this message translates to:
  /// **'Events'**
  String get events;

  /// No description provided for @upcoming.
  ///
  /// In en, this message translates to:
  /// **'Upcoming'**
  String get upcoming;

  /// No description provided for @quickAdd.
  ///
  /// In en, this message translates to:
  /// **'Quick add'**
  String get quickAdd;

  /// No description provided for @durationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String durationMinutes(int minutes);

  /// No description provided for @shown.
  ///
  /// In en, this message translates to:
  /// **'Shown'**
  String get shown;

  /// No description provided for @hidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get hidden;

  /// No description provided for @widgetNoPlans.
  ///
  /// In en, this message translates to:
  /// **'No plans for today'**
  String get widgetNoPlans;

  /// No description provided for @widgetAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get widgetAll;

  /// No description provided for @widgetNoTodos.
  ///
  /// In en, this message translates to:
  /// **'No tasks'**
  String get widgetNoTodos;

  /// No description provided for @widgetAllTodosDone.
  ///
  /// In en, this message translates to:
  /// **'Today\'s tasks are done'**
  String get widgetAllTodosDone;

  /// No description provided for @widgetAllPlansDone.
  ///
  /// In en, this message translates to:
  /// **'Today\'s plans are done'**
  String get widgetAllPlansDone;

  /// No description provided for @widgetLater.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get widgetLater;

  /// No description provided for @widgetDueToday.
  ///
  /// In en, this message translates to:
  /// **'To do today'**
  String get widgetDueToday;

  /// No description provided for @widgetSelectedDayEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing on this day'**
  String get widgetSelectedDayEmpty;

  /// No description provided for @widgetCompletedCountTemplate.
  ///
  /// In en, this message translates to:
  /// **'%n completed'**
  String get widgetCompletedCountTemplate;

  /// No description provided for @widgetMoreCountTemplate.
  ///
  /// In en, this message translates to:
  /// **'%n more'**
  String get widgetMoreCountTemplate;

  /// No description provided for @widgetOverdueCountTemplate.
  ///
  /// In en, this message translates to:
  /// **'%n overdue'**
  String get widgetOverdueCountTemplate;

  /// No description provided for @widgetBackToMonth.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get widgetBackToMonth;

  /// No description provided for @widgetOpenToUpdate.
  ///
  /// In en, this message translates to:
  /// **'Open DaySpark to update'**
  String get widgetOpenToUpdate;

  /// No description provided for @widgetStale.
  ///
  /// In en, this message translates to:
  /// **'Data needs updating'**
  String get widgetStale;

  /// No description provided for @widgetAddTodo.
  ///
  /// In en, this message translates to:
  /// **'+ Task'**
  String get widgetAddTodo;

  /// No description provided for @widgetAddEvent.
  ///
  /// In en, this message translates to:
  /// **'+ Event'**
  String get widgetAddEvent;

  /// No description provided for @widgetQuickAddHint.
  ///
  /// In en, this message translates to:
  /// **'Add a task'**
  String get widgetQuickAddHint;

  /// No description provided for @widgetSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Save failed. Please try again.'**
  String get widgetSaveFailed;

  /// No description provided for @export.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @restoreBackup.
  ///
  /// In en, this message translates to:
  /// **'Restore DaySpark backup'**
  String get restoreBackup;

  /// No description provided for @restoreInvalidFile.
  ///
  /// In en, this message translates to:
  /// **'That file isn\'t a valid DaySpark backup'**
  String get restoreInvalidFile;

  /// No description provided for @backupExportedAt.
  ///
  /// In en, this message translates to:
  /// **'Exported {date}'**
  String backupExportedAt(String date);

  /// No description provided for @duplicates.
  ///
  /// In en, this message translates to:
  /// **'Duplicates'**
  String get duplicates;

  /// No description provided for @failedRows.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get failedRows;

  /// No description provided for @importedRows.
  ///
  /// In en, this message translates to:
  /// **'Imported'**
  String get importedRows;

  /// No description provided for @restoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Restore failed'**
  String get restoreFailed;

  /// No description provided for @import.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get import;

  /// No description provided for @attachments.
  ///
  /// In en, this message translates to:
  /// **'Attachments'**
  String get attachments;

  /// No description provided for @add.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// No description provided for @exportedTo.
  ///
  /// In en, this message translates to:
  /// **'Exported to {path}'**
  String exportedTo(String path);

  /// No description provided for @exportFailed.
  ///
  /// In en, this message translates to:
  /// **'Export failed'**
  String get exportFailed;

  /// No description provided for @noCalendarToImport.
  ///
  /// In en, this message translates to:
  /// **'No calendar found to import into'**
  String get noCalendarToImport;

  /// No description provided for @importFailed.
  ///
  /// In en, this message translates to:
  /// **'Import failed'**
  String get importFailed;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Please try again.'**
  String get error;

  /// No description provided for @endBeforeStart.
  ///
  /// In en, this message translates to:
  /// **'End time must be after start time'**
  String get endBeforeStart;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @scheduleTime.
  ///
  /// In en, this message translates to:
  /// **'Schedule time'**
  String get scheduleTime;

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @noAttachments.
  ///
  /// In en, this message translates to:
  /// **'No attachments'**
  String get noAttachments;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @dayAfterTomorrow.
  ///
  /// In en, this message translates to:
  /// **'Day after'**
  String get dayAfterTomorrow;

  /// No description provided for @nextWeek.
  ///
  /// In en, this message translates to:
  /// **'Next week'**
  String get nextWeek;

  /// No description provided for @thisWeekend.
  ///
  /// In en, this message translates to:
  /// **'This weekend'**
  String get thisWeekend;

  /// No description provided for @timeLabel.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get timeLabel;

  /// No description provided for @custom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get custom;

  /// No description provided for @skip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @inbox.
  ///
  /// In en, this message translates to:
  /// **'Unplanned'**
  String get inbox;

  /// No description provided for @trash.
  ///
  /// In en, this message translates to:
  /// **'Trash'**
  String get trash;

  /// No description provided for @emptyTrash.
  ///
  /// In en, this message translates to:
  /// **'Empty Trash'**
  String get emptyTrash;

  /// No description provided for @permanentDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete Permanently'**
  String get permanentDelete;

  /// No description provided for @moveToTrash.
  ///
  /// In en, this message translates to:
  /// **'Move to Trash'**
  String get moveToTrash;

  /// No description provided for @confirmPermanentDelete.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete? This cannot be undone.'**
  String get confirmPermanentDelete;

  /// No description provided for @confirmEmptyTrash.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete all items in trash?'**
  String get confirmEmptyTrash;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @checkUpdate.
  ///
  /// In en, this message translates to:
  /// **'Check for Updates'**
  String get checkUpdate;

  /// No description provided for @upToDate.
  ///
  /// In en, this message translates to:
  /// **'Already up to date'**
  String get upToDate;

  /// No description provided for @currentVersion.
  ///
  /// In en, this message translates to:
  /// **'Current version'**
  String get currentVersion;

  /// No description provided for @customProvider.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get customProvider;

  /// No description provided for @detectModels.
  ///
  /// In en, this message translates to:
  /// **'Detect Models'**
  String get detectModels;

  /// No description provided for @noModelsFound.
  ///
  /// In en, this message translates to:
  /// **'No models found'**
  String get noModelsFound;

  /// No description provided for @data.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get data;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @deleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get deleted;

  /// No description provided for @deletedOn.
  ///
  /// In en, this message translates to:
  /// **'Deleted on {date}'**
  String deletedOn(String date);

  /// No description provided for @markComplete.
  ///
  /// In en, this message translates to:
  /// **'Mark Complete'**
  String get markComplete;

  /// No description provided for @snooze.
  ///
  /// In en, this message translates to:
  /// **'Snooze'**
  String get snooze;

  /// No description provided for @snoozeOneHour.
  ///
  /// In en, this message translates to:
  /// **'Snooze 1h'**
  String get snoozeOneHour;

  /// No description provided for @reminderChannelDescription.
  ///
  /// In en, this message translates to:
  /// **'Notifications for calendar events and to-dos'**
  String get reminderChannelDescription;

  /// No description provided for @feedback.
  ///
  /// In en, this message translates to:
  /// **'Feedback'**
  String get feedback;

  /// No description provided for @feedbackHint.
  ///
  /// In en, this message translates to:
  /// **'Describe your feedback or bug report...'**
  String get feedbackHint;

  /// No description provided for @feedbackCopied.
  ///
  /// In en, this message translates to:
  /// **'Feedback copied to clipboard'**
  String get feedbackCopied;

  /// No description provided for @schedule.
  ///
  /// In en, this message translates to:
  /// **'Schedule'**
  String get schedule;

  /// No description provided for @eventReminder.
  ///
  /// In en, this message translates to:
  /// **'Event Reminder'**
  String get eventReminder;

  /// No description provided for @todoReminder.
  ///
  /// In en, this message translates to:
  /// **'Task Reminder'**
  String get todoReminder;

  /// No description provided for @snoozedReminder.
  ///
  /// In en, this message translates to:
  /// **'Snoozed reminder'**
  String get snoozedReminder;

  /// No description provided for @eventStartingSoon.
  ///
  /// In en, this message translates to:
  /// **'Event starting soon'**
  String get eventStartingSoon;

  /// No description provided for @alarmStopButton.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get alarmStopButton;

  /// No description provided for @taskDueSoon.
  ///
  /// In en, this message translates to:
  /// **'Task due soon'**
  String get taskDueSoon;

  /// No description provided for @openAttachment.
  ///
  /// In en, this message translates to:
  /// **'Open attachment'**
  String get openAttachment;

  /// No description provided for @attachmentLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Not uploaded'**
  String get attachmentLocalOnly;

  /// No description provided for @attachmentUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This attachment is not available on this device yet'**
  String get attachmentUnavailable;

  /// No description provided for @editTag.
  ///
  /// In en, this message translates to:
  /// **'Edit Tag'**
  String get editTag;

  /// No description provided for @notificationPermission.
  ///
  /// In en, this message translates to:
  /// **'Notification permission'**
  String get notificationPermission;

  /// No description provided for @systemAlarm.
  ///
  /// In en, this message translates to:
  /// **'System Alarm'**
  String get systemAlarm;

  /// No description provided for @systemAlarmDesc.
  ///
  /// In en, this message translates to:
  /// **'Play alarm sound for reminders'**
  String get systemAlarmDesc;

  /// No description provided for @exactAlarmTitle.
  ///
  /// In en, this message translates to:
  /// **'Exact alarm permission'**
  String get exactAlarmTitle;

  /// No description provided for @exactAlarmDesc.
  ///
  /// In en, this message translates to:
  /// **'Grant it so reminders fire at the exact time'**
  String get exactAlarmDesc;

  /// No description provided for @aiParse.
  ///
  /// In en, this message translates to:
  /// **'AI parse'**
  String get aiParse;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow System'**
  String get languageSystem;

  /// No description provided for @languageZh.
  ///
  /// In en, this message translates to:
  /// **'Chinese'**
  String get languageZh;

  /// No description provided for @languageEn.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEn;

  /// No description provided for @reminders.
  ///
  /// In en, this message translates to:
  /// **'Reminders'**
  String get reminders;

  /// No description provided for @reminderBeforeMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count} min before'**
  String reminderBeforeMinutes(int count);

  /// No description provided for @reminderBeforeHours.
  ///
  /// In en, this message translates to:
  /// **'{count} hr before'**
  String reminderBeforeHours(int count);

  /// No description provided for @reminderBeforeDays.
  ///
  /// In en, this message translates to:
  /// **'{count} day before'**
  String reminderBeforeDays(int count);

  /// No description provided for @addReminder.
  ///
  /// In en, this message translates to:
  /// **'Add Reminder'**
  String get addReminder;

  /// No description provided for @noReminders.
  ///
  /// In en, this message translates to:
  /// **'No reminders set'**
  String get noReminders;

  /// No description provided for @reminderTriggerTime.
  ///
  /// In en, this message translates to:
  /// **'Reminder Time'**
  String get reminderTriggerTime;

  /// No description provided for @reminder.
  ///
  /// In en, this message translates to:
  /// **'Reminder'**
  String get reminder;

  /// No description provided for @subtasks.
  ///
  /// In en, this message translates to:
  /// **'Subtasks'**
  String get subtasks;

  /// No description provided for @addSubtask.
  ///
  /// In en, this message translates to:
  /// **'Add subtask'**
  String get addSubtask;

  /// No description provided for @noSubtasks.
  ///
  /// In en, this message translates to:
  /// **'No subtasks'**
  String get noSubtasks;

  /// No description provided for @subtaskHint.
  ///
  /// In en, this message translates to:
  /// **'Subtask text'**
  String get subtaskHint;

  /// No description provided for @rateLimited.
  ///
  /// In en, this message translates to:
  /// **'Rate limited. Visit github.com/{repo}/releases to check manually.'**
  String rateLimited(String repo);

  /// No description provided for @updateCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Update check failed. Visit github.com/{repo}/releases.'**
  String updateCheckFailed(String repo);

  /// No description provided for @markIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Mark incomplete'**
  String get markIncomplete;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get account;

  /// No description provided for @serverUrl.
  ///
  /// In en, this message translates to:
  /// **'Sync server'**
  String get serverUrl;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordRequired.
  ///
  /// In en, this message translates to:
  /// **'Please enter a password'**
  String get passwordRequired;

  /// No description provided for @passwordTooShort.
  ///
  /// In en, this message translates to:
  /// **'Password must be at least 8 characters'**
  String get passwordTooShort;

  /// No description provided for @login.
  ///
  /// In en, this message translates to:
  /// **'Login'**
  String get login;

  /// No description provided for @register.
  ///
  /// In en, this message translates to:
  /// **'Create server user'**
  String get register;

  /// No description provided for @logout.
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// No description provided for @invalidCredentials.
  ///
  /// In en, this message translates to:
  /// **'Invalid email or password'**
  String get invalidCredentials;

  /// No description provided for @authFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed. Check the server address and try again.'**
  String get authFailed;

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get syncNow;

  /// No description provided for @syncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing...'**
  String get syncing;

  /// No description provided for @syncPhaseError.
  ///
  /// In en, this message translates to:
  /// **'Sync error'**
  String get syncPhaseError;

  /// No description provided for @signInAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign in again'**
  String get signInAgain;

  /// No description provided for @reauthBody.
  ///
  /// In en, this message translates to:
  /// **'Your changes are saved on this device. Sign in again to keep syncing.'**
  String get reauthBody;

  /// No description provided for @synced.
  ///
  /// In en, this message translates to:
  /// **'Synced'**
  String get synced;

  /// No description provided for @syncStatusLabel.
  ///
  /// In en, this message translates to:
  /// **'Sync status'**
  String get syncStatusLabel;

  /// No description provided for @syncOfflinePending.
  ///
  /// In en, this message translates to:
  /// **'Offline — changes saved locally'**
  String get syncOfflinePending;

  /// No description provided for @syncActionRequired.
  ///
  /// In en, this message translates to:
  /// **'Action required — sign in again'**
  String get syncActionRequired;

  /// No description provided for @syncActionRejected.
  ///
  /// In en, this message translates to:
  /// **'Action required'**
  String get syncActionRejected;

  /// No description provided for @lastSyncLabel.
  ///
  /// In en, this message translates to:
  /// **'Last Sync'**
  String get lastSyncLabel;

  /// No description provided for @neverSynced.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get neverSynced;

  /// No description provided for @syncRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected: {codes}'**
  String syncRejected(String codes);

  /// No description provided for @sixThings.
  ///
  /// In en, this message translates to:
  /// **'Six Things'**
  String get sixThings;

  /// No description provided for @sixThingsDesc.
  ///
  /// In en, this message translates to:
  /// **'Cap today\'s list at six items with a More fold'**
  String get sixThingsDesc;

  /// No description provided for @moreItems.
  ///
  /// In en, this message translates to:
  /// **'More ({count})'**
  String moreItems(int count);

  /// No description provided for @hideCompleted.
  ///
  /// In en, this message translates to:
  /// **'Hide completed'**
  String get hideCompleted;

  /// Search your calendar
  ///
  /// In en, this message translates to:
  /// **'Search your calendar'**
  String get searchEmptyTitle;

  /// Deleted events and todos wait here until you remove them.
  ///
  /// In en, this message translates to:
  /// **'Deleted events and tasks wait here until you remove them.'**
  String get trashEmptyHint;

  /// Tags group your todos so you can filter by area.
  ///
  /// In en, this message translates to:
  /// **'Tags group your tasks so you can filter by area.'**
  String get tagEmptyHint;

  /// No description provided for @devicesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No devices have reported in yet.'**
  String get devicesEmpty;

  /// No description provided for @deviceLastSeen.
  ///
  /// In en, this message translates to:
  /// **'Last active {time}'**
  String deviceLastSeen(String time);

  /// No description provided for @devicesLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the device list'**
  String get devicesLoadFailed;

  /// No description provided for @taskAllocations.
  ///
  /// In en, this message translates to:
  /// **'Scheduled time'**
  String get taskAllocations;

  /// No description provided for @action.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get action;

  /// No description provided for @unplannedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} unplanned'**
  String unplannedCount(int count);

  /// No description provided for @todayTimeline.
  ///
  /// In en, this message translates to:
  /// **'Today\'s Schedule'**
  String get todayTimeline;

  /// No description provided for @missed.
  ///
  /// In en, this message translates to:
  /// **'Missed'**
  String get missed;

  /// No description provided for @missedTimes.
  ///
  /// In en, this message translates to:
  /// **'Missed {count} times'**
  String missedTimes(int count);

  /// No description provided for @actionNow.
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get actionNow;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @deadline.
  ///
  /// In en, this message translates to:
  /// **'Deadline'**
  String get deadline;

  /// No description provided for @execution.
  ///
  /// In en, this message translates to:
  /// **'Execution'**
  String get execution;

  /// No description provided for @repeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get repeat;

  /// No description provided for @repeatNever.
  ///
  /// In en, this message translates to:
  /// **'Does not repeat'**
  String get repeatNever;

  /// No description provided for @repeatDaily.
  ///
  /// In en, this message translates to:
  /// **'Every day'**
  String get repeatDaily;

  /// No description provided for @repeatWeekly.
  ///
  /// In en, this message translates to:
  /// **'Every week'**
  String get repeatWeekly;

  /// No description provided for @repeatMonthly.
  ///
  /// In en, this message translates to:
  /// **'Every month'**
  String get repeatMonthly;

  /// No description provided for @repeatYearly.
  ///
  /// In en, this message translates to:
  /// **'Every year'**
  String get repeatYearly;

  /// No description provided for @startTime.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get startTime;

  /// No description provided for @endTime.
  ///
  /// In en, this message translates to:
  /// **'End'**
  String get endTime;

  /// No description provided for @discardChanges.
  ///
  /// In en, this message translates to:
  /// **'Discard changes?'**
  String get discardChanges;

  /// No description provided for @keepEditing.
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get keepEditing;

  /// No description provided for @discard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get discard;

  /// No description provided for @removeAttachment.
  ///
  /// In en, this message translates to:
  /// **'Remove attachment'**
  String get removeAttachment;

  /// No description provided for @removeSubtask.
  ///
  /// In en, this message translates to:
  /// **'Remove subtask'**
  String get removeSubtask;

  /// No description provided for @duration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration;

  /// No description provided for @searchFailed.
  ///
  /// In en, this message translates to:
  /// **'Search failed. Please try again.'**
  String get searchFailed;

  /// No description provided for @deadlineRow.
  ///
  /// In en, this message translates to:
  /// **'Deadline'**
  String get deadlineRow;

  /// No description provided for @calendarHasContents.
  ///
  /// In en, this message translates to:
  /// **'This calendar holds {events} events and {todos} tasks.'**
  String calendarHasContents(int events, int todos);

  /// No description provided for @moveContentsTo.
  ///
  /// In en, this message translates to:
  /// **'Move them to'**
  String get moveContentsTo;

  /// No description provided for @deleteCalendarAndContents.
  ///
  /// In en, this message translates to:
  /// **'Delete them with the calendar'**
  String get deleteCalendarAndContents;

  /// No description provided for @nothingToExport.
  ///
  /// In en, this message translates to:
  /// **'Nothing to export yet'**
  String get nothingToExport;

  /// No description provided for @accountLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your account.'**
  String get accountLoadFailed;

  /// No description provided for @copyFeedback.
  ///
  /// In en, this message translates to:
  /// **'Copy feedback'**
  String get copyFeedback;

  /// No description provided for @couldNotOpenLink.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open that link.'**
  String get couldNotOpenLink;

  /// No description provided for @deleteThisOccurrence.
  ///
  /// In en, this message translates to:
  /// **'This occurrence only'**
  String get deleteThisOccurrence;

  /// No description provided for @deleteWholeSeries.
  ///
  /// In en, this message translates to:
  /// **'The whole series'**
  String get deleteWholeSeries;

  /// No description provided for @repeatUntil.
  ///
  /// In en, this message translates to:
  /// **'until {date}'**
  String repeatUntil(String date);

  /// No description provided for @tagNameRequired.
  ///
  /// In en, this message translates to:
  /// **'Tag name is required.'**
  String get tagNameRequired;

  /// No description provided for @tagNameTooLong.
  ///
  /// In en, this message translates to:
  /// **'Tag names can be at most {count} characters.'**
  String tagNameTooLong(int count);

  /// No description provided for @tagDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Remove the tag \"{name}\"? It will be removed from every task that uses it.'**
  String tagDeleteBody(String name);

  /// No description provided for @calendarNameRequired.
  ///
  /// In en, this message translates to:
  /// **'Calendar name is required.'**
  String get calendarNameRequired;

  /// No description provided for @importIcs.
  ///
  /// In en, this message translates to:
  /// **'Import .ics'**
  String get importIcs;

  /// No description provided for @exportIcs.
  ///
  /// In en, this message translates to:
  /// **'Export .ics'**
  String get exportIcs;

  /// No description provided for @notes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get notes;

  /// No description provided for @notesHint.
  ///
  /// In en, this message translates to:
  /// **'Add notes'**
  String get notesHint;

  /// No description provided for @byDate.
  ///
  /// In en, this message translates to:
  /// **'By date'**
  String get byDate;

  /// No description provided for @showCompleted.
  ///
  /// In en, this message translates to:
  /// **'Show completed'**
  String get showCompleted;

  /// No description provided for @clearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clearFilters;

  /// No description provided for @allLabel.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get allLabel;

  /// No description provided for @other.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get other;

  /// No description provided for @setDefaultCalendar.
  ///
  /// In en, this message translates to:
  /// **'Set as default calendar'**
  String get setDefaultCalendar;

  /// No description provided for @notificationsPlatformDefault.
  ///
  /// In en, this message translates to:
  /// **'This platform uses the system notification settings; there are no extra in-app options.'**
  String get notificationsPlatformDefault;

  /// No description provided for @general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get general;

  /// No description provided for @accountAndSync.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get accountAndSync;

  /// No description provided for @allDayLabel.
  ///
  /// In en, this message translates to:
  /// **'All day'**
  String get allDayLabel;

  /// No description provided for @moreActions.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get moreActions;

  /// No description provided for @nextDay.
  ///
  /// In en, this message translates to:
  /// **'Next day'**
  String get nextDay;

  /// No description provided for @trayShowWindow.
  ///
  /// In en, this message translates to:
  /// **'Show DaySpark'**
  String get trayShowWindow;

  /// No description provided for @trayQuickCapture.
  ///
  /// In en, this message translates to:
  /// **'Quick capture'**
  String get trayQuickCapture;

  /// No description provided for @trayAddDesktopWidget.
  ///
  /// In en, this message translates to:
  /// **'Add desktop widget'**
  String get trayAddDesktopWidget;

  /// No description provided for @trayQuit.
  ///
  /// In en, this message translates to:
  /// **'Quit'**
  String get trayQuit;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {


  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en': return AppLocalizationsEn();
    case 'zh': return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.'
  );
}
