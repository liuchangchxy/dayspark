/// Optional narrowing applied on top of a Search query (R12 B3.4).
///
/// The filter is stored in SharedPreferences and passed down to the DAO as
/// plain where conditions; relevance ordering is untouched. Every field has an
/// "empty" value so a fresh install searches without any filter.
library;

enum SearchStatusFilter { any, open, completed }

enum SearchDatePreset { any, today, next7Days, thisMonth, custom }

class SearchFilter {
  const SearchFilter({
    this.status = SearchStatusFilter.any,
    this.datePreset = SearchDatePreset.any,
    this.dateFrom,
    this.dateTo,
    this.calendarId,
    this.tagId,
  });

  final SearchStatusFilter status;
  final SearchDatePreset datePreset;

  /// Inclusive local day boundaries used when [datePreset] is custom.
  final DateTime? dateFrom;
  final DateTime? dateTo;
  final int? calendarId;
  final int? tagId;

  bool get isEmpty =>
      status == SearchStatusFilter.any &&
      datePreset == SearchDatePreset.any &&
      calendarId == null &&
      tagId == null;

  int get activeCount {
    var count = 0;
    if (status != SearchStatusFilter.any) count++;
    if (datePreset != SearchDatePreset.any) count++;
    if (calendarId != null) count++;
    if (tagId != null) count++;
    return count;
  }

  SearchFilter copyWith({
    SearchStatusFilter? status,
    SearchDatePreset? datePreset,
    Object? dateFrom = _unset,
    Object? dateTo = _unset,
    Object? calendarId = _unset,
    Object? tagId = _unset,
  }) => SearchFilter(
    status: status ?? this.status,
    datePreset: datePreset ?? this.datePreset,
    dateFrom: identical(dateFrom, _unset) ? this.dateFrom : dateFrom as DateTime?,
    dateTo: identical(dateTo, _unset) ? this.dateTo : dateTo as DateTime?,
    calendarId: identical(calendarId, _unset)
        ? this.calendarId
        : calendarId as int?,
    tagId: identical(tagId, _unset) ? this.tagId : tagId as int?,
  );

  /// Resolves the preset to a half-open `[from, to)` local interval.
  ///
  /// Returns null when no date restriction applies. Custom ranges with only one
  /// bound are open-ended on the missing side.
  ({DateTime? from, DateTime? to}) resolveRange(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    switch (datePreset) {
      case SearchDatePreset.any:
        return (from: null, to: null);
      case SearchDatePreset.today:
        return (from: today, to: today.add(const Duration(days: 1)));
      case SearchDatePreset.next7Days:
        return (from: today, to: today.add(const Duration(days: 7)));
      case SearchDatePreset.thisMonth:
        return (
          from: DateTime(now.year, now.month),
          to: DateTime(now.year, now.month + 1),
        );
      case SearchDatePreset.custom:
        final from = dateFrom == null
            ? null
            : DateTime(dateFrom!.year, dateFrom!.month, dateFrom!.day);
        final to = dateTo == null
            ? null
            : DateTime(dateTo!.year, dateTo!.month, dateTo!.day)
                  .add(const Duration(days: 1));
        return (from: from, to: to);
    }
  }

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'datePreset': datePreset.name,
    if (dateFrom != null) 'dateFrom': dateFrom!.toIso8601String(),
    if (dateTo != null) 'dateTo': dateTo!.toIso8601String(),
    if (calendarId != null) 'calendarId': calendarId,
    if (tagId != null) 'tagId': tagId,
  };

  static SearchFilter fromJson(Map<String, dynamic> json) {
    T byName<T extends Enum>(List<T> values, Object? raw, T fallback) =>
        values.firstWhere((v) => v.name == raw, orElse: () => fallback);
    return SearchFilter(
      status: byName(SearchStatusFilter.values, json['status'], SearchStatusFilter.any),
      datePreset: byName(
        SearchDatePreset.values,
        json['datePreset'],
        SearchDatePreset.any,
      ),
      dateFrom: DateTime.tryParse(json['dateFrom'] as String? ?? ''),
      dateTo: DateTime.tryParse(json['dateTo'] as String? ?? ''),
      calendarId: json['calendarId'] is num ? (json['calendarId'] as num).toInt() : null,
      tagId: json['tagId'] is num ? (json['tagId'] as num).toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SearchFilter &&
      other.status == status &&
      other.datePreset == datePreset &&
      other.dateFrom == dateFrom &&
      other.dateTo == dateTo &&
      other.calendarId == calendarId &&
      other.tagId == tagId;

  @override
  int get hashCode =>
      Object.hash(status, datePreset, dateFrom, dateTo, calendarId, tagId);
}

const Object _unset = Object();
