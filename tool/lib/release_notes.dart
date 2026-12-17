import 'package:collection/collection.dart';

import 'github.dart';

const _categoryTitles = {
  'in ai': 'AI',
  'in api': 'API',
  'in ci': 'CI',
  'in cli': 'CLI',
  'in devtools': 'DevTools',
  'in docs / website': 'Docs / Website',
  'in dtd': 'Dart Tooling Daemon',
  'in flutter sidebar': 'Flutter Sidebar',
  'in flutter widget preview': 'Flutter Widget Preview',
  'in lsp/analysis server': 'LSP / Analysis Server',
  'in other': 'Misc',
};

const _labelPriorities = <String, int>{
  'in flutter': 1,
  'in flutter widget preview': 2,
  'in editor': 3,
  'in lsp/analysis server': 4,
  'in ai': 5,
  'in devtools': 6,
  'in flutter sidebar': 7,
  'in testing': 8,
  'in coverage': 9,
  'in debugging': 10,
  'in commands': 11,
  'in cli': 12,
  'in views': 13,
  'in remote': 14,
  'in tasks': 15,
  'in dtd': 16,
  'in api': 17,
  'in dart': 18,
  'in desktop': 19,
  'in web': 20,
  'in docs / website': 21,
  'in ci': 22,
  'in other': 5000,
};

/// A single bullet item in generated release notes, representing either a
/// standalone PR/issue or an issue combined with its closing PR(s).
class ReleaseNoteEntry {
  /// The primary issue or PR number used for sorting within a category.
  final int primaryNumber;

  /// Ordered issue and PR numbers to link in the entry prefix.
  final List<int> numbers;

  /// The raw issue or PR title before final release-note editing.
  final String title;

  /// The winning category label (for example, `in flutter` or
  /// `relies on sdk changes`).
  final String primaryLabel;

  /// External PR authors to credit in this entry.
  final List<Contributor> contributors;

  /// Creates a [ReleaseNoteEntry].
  const ReleaseNoteEntry({
    required this.primaryNumber,
    required this.numbers,
    required this.title,
    required this.primaryLabel,
    required this.contributors,
  });
}

/// The combined release note entries and any cross-milestone warnings found
/// while linking issues and PRs.
class CombineResult {
  /// Release note entries ready for grouping and rendering.
  final List<ReleaseNoteEntry> entries;

  /// Human-readable warnings about linked items in other milestones.
  final List<String> warnings;

  /// Creates a [CombineResult].
  const CombineResult({
    required this.entries,
    required this.warnings,
  });
}

/// Indexes [items] by number, excluding any labeled `non-functional`.
Map<int, MilestoneItem> filterFunctionalItems(List<MilestoneItem> items) {
  return {
    for (final item in items)
      if (!item.labels.contains('non-functional')) item.number: item,
  };
}

/// Finds authoritative closing links between functional issues and merged PRs
/// in [milestone], returning PR numbers grouped by issue, all linked PR numbers,
/// and warnings for links pointing outside [milestone].
({
  Map<int, Set<int>> prsByIssue,
  Set<int> linkedPrNumbers,
  Set<String> warnings,
}) findClosingLinks({
  required Milestone milestone,
  required Map<int, MilestoneItem> issuesByNumber,
  required Map<int, MilestoneItem> prsByNumber,
  required String repoFullName,
}) {
  final prsByIssue = <int, Set<int>>{};
  final linkedPrNumbers = <int>{};
  final warnings = <String>{};

  for (final issue in issuesByNumber.values) {
    for (final ref in issue.linkedReferences) {
      if (ref.repository != repoFullName || ref.state != 'MERGED') {
        continue;
      }
      if (prsByNumber.containsKey(ref.number)) {
        prsByIssue.putIfAbsent(issue.number, () => {}).add(ref.number);
        linkedPrNumbers.add(ref.number);
      } else if (ref.milestoneNumber != milestone.number) {
        warnings.add(
          'Warning: Issue #${issue.number} was closed by PR #${ref.number}, '
          'which is not in milestone ${milestone.title} '
          '(milestone: ${ref.milestoneTitle ?? 'none'}).',
        );
      }
    }
  }

  for (final pr in prsByNumber.values) {
    for (final ref in pr.linkedReferences) {
      if (ref.repository != repoFullName) {
        continue;
      }
      if (issuesByNumber.containsKey(ref.number)) {
        prsByIssue.putIfAbsent(ref.number, () => {}).add(pr.number);
        linkedPrNumbers.add(pr.number);
      } else if (ref.milestoneNumber != milestone.number) {
        warnings.add(
          'Warning: PR #${pr.number} closes #${ref.number}, '
          'which is not in milestone ${milestone.title} '
          '(milestone: ${ref.milestoneTitle ?? 'none'}).',
        );
      }
    }
  }

  return (
    prsByIssue: prsByIssue,
    linkedPrNumbers: linkedPrNumbers,
    warnings: warnings,
  );
}

/// Returns a deduplicated list of external PR authors from [prs], excluding any
/// login in [excludedLogins] (case-insensitive).
List<Contributor> getExternalContributors(
  Iterable<MilestoneItem> prs,
  Set<String> excludedLogins,
) {
  final normalizedExcluded = {
    for (final login in excludedLogins) login.toLowerCase(),
  };
  final seenLogins = <String>{};
  final contributors = <Contributor>[];

  for (final pr in prs) {
    final author = pr.author;
    if (author == null) continue;
    final normalizedLogin = author.login.toLowerCase();
    if (normalizedExcluded.contains(normalizedLogin)) continue;
    if (seenLogins.add(normalizedLogin)) {
      contributors.add(author);
    }
  }

  return contributors;
}

/// Filters out `non-functional` items, collapses linked issues and PRs into
/// combined entries, and preserves unlinked functional PRs as standalone entries.
CombineResult combineMilestoneItems({
  required Milestone milestone,
  required List<MilestoneItem> issues,
  required List<MilestoneItem> pullRequests,
  required String repoFullName,
  required Set<String> excludedContributors,
}) {
  // Filter out non-functional items before linking so a functional PR closing
  // a non-functional issue stays standalone instead of being swallowed.
  final issuesByNumber = filterFunctionalItems(issues);
  final prsByNumber = filterFunctionalItems(pullRequests);

  final links = findClosingLinks(
    milestone: milestone,
    issuesByNumber: issuesByNumber,
    prsByNumber: prsByNumber,
    repoFullName: repoFullName,
  );

  final entries = <ReleaseNoteEntry>[
    for (final issue in issuesByNumber.values)
      () {
        final prNumbers =
            (links.prsByIssue[issue.number] ?? const <int>{}).toList()..sort();
        final linkedPrs = [
          for (final prNumber in prNumbers) prsByNumber[prNumber]!,
        ];
        final combinedLabels = {
          ...issue.labels,
          for (final pr in linkedPrs) ...pr.labels,
        };
        return ReleaseNoteEntry(
          primaryNumber: issue.number,
          numbers: [issue.number, ...prNumbers],
          title: issue.title,
          primaryLabel: getPrimaryLabel(combinedLabels),
          contributors:
              getExternalContributors(linkedPrs, excludedContributors),
        );
      }(),
    for (final pr in prsByNumber.values)
      if (!links.linkedPrNumbers.contains(pr.number))
        ReleaseNoteEntry(
          primaryNumber: pr.number,
          numbers: [pr.number],
          title: pr.title,
          primaryLabel: getPrimaryLabel(pr.labels),
          contributors: getExternalContributors([pr], excludedContributors),
        ),
  ];

  return CombineResult(
    entries: entries,
    warnings: links.warnings.toList(),
  );
}

/// Picks the highest-priority `in ` or `relies on sdk` label from [labels],
/// falling back to `in other`.
String getPrimaryLabel(Iterable<String> labels) {
  final labelNames = labels
      .where((l) => l.startsWith('in ') || l.startsWith('relies on sdk'))
      .toList();

  return sortLabels(labelNames, forPrimarySelection: true).firstOrNull ??
      'in other';
}

/// Maps a primary label (such as `in dtd` or `in other`) to its release-notes
/// section heading.
String getCategoryTitle(String label) {
  if (_categoryTitles.containsKey(label)) {
    return _categoryTitles[label]!;
  } else if (label.startsWith('in ')) {
    return label.substring(3, 4).toUpperCase() + label.substring(4);
  } else {
    throw 'Unhandled label: "$label"';
  }
}

/// Sorts category labels either for selecting an item's primary category
/// (`relies on sdk` first) or for ordering markdown sections (`relies on sdk`
/// last).
List<String> sortLabels(
  List<String> labels, {
  required bool forPrimarySelection,
}) {
  // Use this label first for primary selection, but sort it at the end for
  // display.
  final reliesOnSdkRank = forPrimarySelection ? 0 : 10000;
  final labelRanks = {
    for (final label in labels)
      label: _labelPriorities[label] ??
          (label.startsWith('relies on sdk') ? reliesOnSdkRank : null),
  };

  return labels.sortedBy<num>((label) => labelRanks[label] ?? 1000);
}

/// Formats `[@login](url) contributed ` prefixes for external [contributors],
/// or an empty string if there are none.
String formatContributorPrefix(List<Contributor> contributors) {
  if (contributors.isEmpty) return '';
  final mentions = [
    for (final c in contributors) '[@${c.login}](${c.url})',
  ];
  final formattedList = switch (mentions.length) {
    1 => mentions.single,
    2 => '${mentions[0]} and ${mentions[1]}',
    _ =>
      '${mentions.take(mentions.length - 1).join(', ')}, and ${mentions.last}',
  };
  return '$formattedList contributed ';
}

/// Formats a single [ReleaseNoteEntry] as a markdown bullet line.
String formatReleaseNoteBullet(
  ReleaseNoteEntry entry, {
  required String repoFullName,
}) {
  final links = entry.numbers
      .map((n) => '[#$n](https://github.com/$repoFullName/issues/$n)')
      .join('/');
  final contributorPrefix = formatContributorPrefix(entry.contributors);
  final title = entry.title.trim();
  final formattedTitle = title.endsWith('.') ? title : '$title.';
  return '- $links: $contributorPrefix$formattedTitle';
}

/// Parses a version milestone [title] such as `v3.150.0` (or `v3.150`) into
/// its `major`, `minor`, and `majorMinor` components.
///
/// Throws if [title] is not a supported version milestone format.
({String major, String minor, String majorMinor}) parseMilestoneVersion(
  String title,
) {
  final match = RegExp(r'^v(\d+)\.(\d+)(?:\.(\d+))?$').firstMatch(title);
  if (match == null) {
    throw 'Unsupported milestone "$title": release notes require a version '
        'milestone matching v<major>.<minor>[.<patch>] (for example, v3.150.0).';
  }
  final major = match.group(1)!;
  final minor = match.group(2)!;
  return (major: major, minor: minor, majorMinor: '$major.$minor');
}

/// Renders the complete release notes markdown document for [milestone] and
/// [entries] dated [date].
String renderReleaseNotes({
  required Milestone milestone,
  required List<ReleaseNoteEntry> entries,
  required DateTime date,
  required String repoFullName,
}) {
  final version = parseMilestoneVersion(milestone.title);
  final output = StringBuffer();

  output.writeln('---');
  output.writeln('title: v${version.majorMinor}');
  output.writeln('sort_order: '
      'v${version.major.padLeft(4, '0')}'
      '_${version.minor.padLeft(4, '0')}');
  output.writeln('excerpt: "..."');
  output.writeln('---');
  output.writeln('');

  final year = date.year;
  final month = date.month.toString().padLeft(2, '0');
  output.writeln('# ${milestone.title} _$year-$month-??_');
  output.writeln('');

  final entriesByLabel = <String, List<ReleaseNoteEntry>>{};
  for (final entry in entries) {
    entriesByLabel.putIfAbsent(entry.primaryLabel, () => []).add(entry);
  }

  final labels =
      sortLabels(entriesByLabel.keys.toList(), forPrimarySelection: false);
  for (final label in labels) {
    final categoryEntries = entriesByLabel[label]!
      ..sort((a, b) => b.primaryNumber.compareTo(a.primaryNumber));
    String category;
    String? text;
    if (label.startsWith('relies on sdk')) {
      category = 'Features/Fixes Enabled with Future SDKs';
      text =
          'The following items depend on changes to the Dart/Flutter SDKs that have not yet been released to stable channels. '
          'They may be available to test in the current beta/master channels and will show up in future SDK releases.';
    } else {
      category = getCategoryTitle(label);
    }
    output.writeln('## $category');
    output.writeln('');
    if (text != null) {
      output.writeln(text);
      output.writeln('');
    }
    for (final entry in categoryEntries) {
      output
          .writeln(formatReleaseNoteBullet(entry, repoFullName: repoFullName));
    }
    output.writeln('');
  }

  return output.toString();
}
