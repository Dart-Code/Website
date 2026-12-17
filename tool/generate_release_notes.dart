import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

const _repoOwner = 'Dart-Code';
const _repoName = 'Dart-Code';
const _repoFullName = '$_repoOwner/$_repoName';
const _excludedContributors = {'dantup', 'dantupbot'};

const _openMilestonesQuery = r'''
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    milestones(first: 100, states: [OPEN]) {
      nodes {
        number
        title
        progressPercentage
      }
    }
  }
}
''';

const _searchMilestonesQuery = r'''
query($owner: String!, $name: String!, $query: String!) {
  repository(owner: $owner, name: $name) {
    milestones(first: 20, query: $query, states: [OPEN, CLOSED]) {
      nodes {
        number
        title
        progressPercentage
      }
    }
  }
}
''';

const _milestoneIssuesQuery = r'''
query($owner: String!, $name: String!, $milestoneNumber: Int!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    milestone(number: $milestoneNumber) {
      issues(first: 100, states: [CLOSED], after: $cursor) {
        pageInfo {
          hasNextPage
          endCursor
        }
        nodes {
          number
          title
          labels(first: 100) {
            nodes {
              name
            }
          }
          closedByPullRequestsReferences(first: 100, includeClosedPrs: false) {
            nodes {
              number
              state
              repository {
                nameWithOwner
              }
              milestone {
                number
                title
              }
            }
          }
        }
      }
    }
  }
}
''';

const _milestonePullRequestsQuery = r'''
query($owner: String!, $name: String!, $milestoneNumber: Int!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    milestone(number: $milestoneNumber) {
      pullRequests(first: 100, states: [MERGED], after: $cursor) {
        pageInfo {
          hasNextPage
          endCursor
        }
        nodes {
          number
          title
          author {
            login
            url
          }
          labels(first: 100) {
            nodes {
              name
            }
          }
          closingIssuesReferences(first: 100) {
            nodes {
              number
              state
              repository {
                nameWithOwner
              }
              milestone {
                number
                title
              }
            }
          }
        }
      }
    }
  }
}
''';

Future<void> main(List<String> args) async {
  if (args.length > 1) {
    throw 'Usage: dart run tool/generate_release_notes.dart [milestone-title]';
  }

  Directory.current = path.dirname(Platform.script.toFilePath());

  final token = _getGitHubToken();
  final client = _GitHubGraphQlClient(token);

  try {
    final milestone = await _selectMilestone(
      client,
      requestedTitle: args.firstOrNull,
    );
    final name = milestone['title'] as String;
    final milestoneNumber = milestone['number'] as int;

    final versionSegments = name.replaceAll('v', '').split('.');
    final majorMinorVersion = versionSegments.take(2).join('.');
    final outputRelativeFilePath =
        path.join('..', '_releases', 'v$majorMinorVersion.md');
    final outputFilePath =
        path.normalize(path.absolute(outputRelativeFilePath));
    final outputFile = File(outputFilePath);
    print('Writing release notes for $name to $outputFile');

    final output = StringBuffer();

    output.writeln('---');
    output.writeln('title: v$majorMinorVersion');
    output.writeln('sort_order: '
        'v${versionSegments[0].padLeft(4, '0')}'
        '_${versionSegments[1].padLeft(4, '0')}');
    output.writeln('excerpt: "..."');
    output.writeln('---');
    output.writeln('');

    final now = DateTime.now();
    final year = now.year;
    final month = now.month.toString().padLeft(2, '0');
    output.writeln('# $name _$year-$month-??_');
    output.writeln('');

    final issues = await _fetchMilestoneItems(
      client,
      milestoneNumber: milestoneNumber,
      query: _milestoneIssuesQuery,
      connectionField: 'issues',
      referenceField: 'closedByPullRequestsReferences',
    );
    final prs = await _fetchMilestoneItems(
      client,
      milestoneNumber: milestoneNumber,
      query: _milestonePullRequestsQuery,
      connectionField: 'pullRequests',
      referenceField: 'closingIssuesReferences',
    );

    // Filter out non-functional items before linking so a functional PR closing
    // a non-functional issue stays standalone instead of being swallowed.
    final issuesByNumber = {
      for (final issue in issues)
        if (!issue.labels.contains('non-functional')) issue.number: issue,
    };
    final prsByNumber = {
      for (final pr in prs)
        if (!pr.labels.contains('non-functional')) pr.number: pr,
    };

    final linkedPrsByIssue = <int, Set<int>>{};
    final linkedPrNumbers = <int>{};
    final warnings = <String>{};

    for (final issue in issuesByNumber.values) {
      for (final ref in issue.linkedReferences) {
        if (ref.repository != _repoFullName || ref.state != 'MERGED') {
          continue;
        }
        if (prsByNumber.containsKey(ref.number)) {
          linkedPrsByIssue.putIfAbsent(issue.number, () => {}).add(ref.number);
          linkedPrNumbers.add(ref.number);
        } else if (ref.milestoneNumber != milestoneNumber) {
          warnings.add(
            'Warning: Issue #${issue.number} was closed by PR #${ref.number}, '
            'which is not in milestone $name '
            '(milestone: ${ref.milestoneTitle ?? 'none'}).',
          );
        }
      }
    }

    for (final pr in prsByNumber.values) {
      for (final ref in pr.linkedReferences) {
        if (ref.repository != _repoFullName) {
          continue;
        }
        if (issuesByNumber.containsKey(ref.number)) {
          linkedPrsByIssue.putIfAbsent(ref.number, () => {}).add(pr.number);
          linkedPrNumbers.add(pr.number);
        } else if (ref.milestoneNumber != milestoneNumber) {
          warnings.add(
            'Warning: PR #${pr.number} closes #${ref.number}, '
            'which is not in milestone $name '
            '(milestone: ${ref.milestoneTitle ?? 'none'}).',
          );
        }
      }
    }

    final entries = <_ReleaseNoteEntry>[
      for (final issue in issuesByNumber.values)
        () {
          final prNumbers = (linkedPrsByIssue[issue.number] ?? const <int>{})
              .toList()
            ..sort();
          final combinedLabels = {
            ...issue.labels,
            for (final prNumber in prNumbers) ...prsByNumber[prNumber]!.labels,
          };
          return _ReleaseNoteEntry(
            primaryNumber: issue.number,
            numbers: [issue.number, ...prNumbers],
            title: issue.title,
            primaryLabel: _getPrimaryLabel(combinedLabels),
            contributors: _externalContributors([
              for (final prNumber in prNumbers) prsByNumber[prNumber]!,
            ]),
          );
        }(),
      for (final pr in prsByNumber.values)
        if (!linkedPrNumbers.contains(pr.number))
          _ReleaseNoteEntry(
            primaryNumber: pr.number,
            numbers: [pr.number],
            title: pr.title,
            primaryLabel: _getPrimaryLabel(pr.labels),
            contributors: _externalContributors([pr]),
          ),
    ];

    final entriesByLabel = <String, List<_ReleaseNoteEntry>>{};
    for (final entry in entries) {
      entriesByLabel.putIfAbsent(entry.primaryLabel, () => []).add(entry);
    }

    final labels =
        _sortLabels(entriesByLabel.keys.toList(), forPrimarySelection: false);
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
        category = _getLabelTitle(label);
      }
      output.writeln('## $category');
      output.writeln('');
      if (text != null) {
        output.writeln(text);
        output.writeln('');
      }
      for (final entry in categoryEntries) {
        final links = entry.numbers
            .map((n) => '[#$n](https://github.com/$_repoFullName/issues/$n)')
            .join('/');
        final contributorPrefix = _formatContributorPrefix(entry.contributors);
        final title = entry.title.trim();
        final formattedTitle = title.endsWith('.') ? title : '$title.';
        output.writeln('- $links: $contributorPrefix$formattedTitle');
      }
      output.writeln('');
    }

    outputFile.writeAsStringSync(output.toString());
    print('Done!');
    print('');
    for (final warning in warnings) {
      stderr.writeln(warning);
    }
    stderr.writeln(
        "Don't forget to review the relies-on-sdk-changes issues for items shipped in a recent stable release!");
  } finally {
    client.close();
  }
}

String _getPrimaryLabel(Iterable<String> labels) {
  final labelNames = labels
      .where((l) => l.startsWith('in ') || l.startsWith('relies on sdk'))
      .toList();

  return _sortLabels(labelNames, forPrimarySelection: true).firstOrNull ??
      'in other';
}

String _getLabelTitle(String label) {
  const titles = {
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
  if (titles.containsKey(label)) {
    return titles[label]!;
  } else if (label.startsWith('in ')) {
    return label.substring(3, 4).toUpperCase() + label.substring(4);
  } else {
    throw 'Unhandled label: "$label"';
  }
}

List<String> _sortLabels(List<String> labels,
    {required bool forPrimarySelection}) {
  // Use this label first for primary selection, but sort it at the end for
  // display.
  final reliesOnSdkRank = forPrimarySelection ? 0 : 10000;
  const priorities = <String, int?>{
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
  final labelRanks = {
    for (final label in labels)
      label: priorities[label] ??
          (label.startsWith('relies on sdk') ? reliesOnSdkRank : null),
  };

  return labels.sortedBy<num>((label) => labelRanks[label] ?? 1000);
}

List<_Contributor> _externalContributors(Iterable<_MilestoneItem> prs) {
  final seenLogins = <String>{};
  final contributors = <_Contributor>[];
  for (final pr in prs) {
    final author = pr.author;
    if (author == null) continue;
    final normalizedLogin = author.login.toLowerCase();
    if (_excludedContributors.contains(normalizedLogin)) continue;
    if (seenLogins.add(normalizedLogin)) {
      contributors.add(author);
    }
  }
  return contributors;
}

String _formatContributorPrefix(List<_Contributor> contributors) {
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

String _getGitHubToken() {
  for (final envVar in ['GITHUB_TOKEN', 'GH_TOKEN']) {
    final token = Platform.environment[envVar]?.trim();
    if (token != null && token.isNotEmpty) {
      return token;
    }
  }

  try {
    final result = Process.runSync('gh', ['auth', 'token']);
    if (result.exitCode == 0) {
      final token = (result.stdout as String).trim();
      if (token.isNotEmpty) {
        return token;
      }
    }
  } on ProcessException {
    // Fall through to error below if `gh` is not installed.
  }

  throw 'A GitHub token is required to query the GitHub GraphQL API. '
      'Set GITHUB_TOKEN or GH_TOKEN, or authenticate with `gh auth login`.';
}

Future<Map<String, Object?>> _selectMilestone(
  _GitHubGraphQlClient client, {
  String? requestedTitle,
}) async {
  if (requestedTitle != null) {
    final data = await client.query(_searchMilestonesQuery, {
      'owner': _repoOwner,
      'name': _repoName,
      'query': requestedTitle,
    });
    final repository = data['repository'] as Map<String, Object?>;
    final milestones = repository['milestones'] as Map<String, Object?>;
    final nodes =
        (milestones['nodes'] as List<Object?>).cast<Map<String, Object?>>();
    final match = nodes.firstWhereOrNull((m) => m['title'] == requestedTitle);
    if (match == null) {
      throw 'Milestone "$requestedTitle" not found.';
    }
    return match;
  }

  final data = await client.query(_openMilestonesQuery, {
    'owner': _repoOwner,
    'name': _repoName,
  });
  final repository = data['repository'] as Map<String, Object?>;
  final milestones = repository['milestones'] as Map<String, Object?>;
  final nodes = (milestones['nodes'] as List<Object?>)
      .cast<Map<String, Object?>>()
      .where((m) => (m['title'] as String).startsWith('v'))
      .toList();
  if (nodes.isEmpty) {
    throw 'No open version milestones found.';
  }
  nodes.sort((a, b) {
    final progressCompare = (b['progressPercentage'] as num)
        .compareTo(a['progressPercentage'] as num);
    if (progressCompare != 0) return progressCompare;
    return (a['number'] as int).compareTo(b['number'] as int);
  });
  return nodes.first;
}

Future<List<_MilestoneItem>> _fetchMilestoneItems(
  _GitHubGraphQlClient client, {
  required int milestoneNumber,
  required String query,
  required String connectionField,
  required String referenceField,
}) async {
  final items = <_MilestoneItem>[];
  String? cursor;

  while (true) {
    final data = await client.query(query, {
      'owner': _repoOwner,
      'name': _repoName,
      'milestoneNumber': milestoneNumber,
      'cursor': cursor,
    });
    final repository = data['repository'] as Map<String, Object?>;
    final milestone = repository['milestone'] as Map<String, Object?>?;
    if (milestone == null) {
      throw 'Milestone #$milestoneNumber not found.';
    }

    final connection = milestone[connectionField] as Map<String, Object?>;
    final nodes =
        (connection['nodes'] as List<Object?>).cast<Map<String, Object?>>();
    for (final node in nodes) {
      items.add(_MilestoneItem.fromJson(node, referenceField: referenceField));
    }

    final pageInfo = connection['pageInfo'] as Map<String, Object?>;
    if (pageInfo['hasNextPage'] != true) {
      break;
    }
    cursor = pageInfo['endCursor'] as String?;
    if (cursor == null) {
      break;
    }
  }

  return items;
}

class _GitHubGraphQlClient {
  static final _endpoint = Uri.parse('https://api.github.com/graphql');
  final http.Client _client = http.Client();
  final String _token;

  _GitHubGraphQlClient(this._token);

  Future<Map<String, Object?>> query(
    String query, [
    Map<String, Object?> variables = const {},
  ]) async {
    final resp = await _client.post(
      _endpoint,
      headers: {
        'Authorization': 'bearer $_token',
        'Content-Type': 'application/json',
        'User-Agent': 'Dart-Code-Website',
      },
      body: jsonEncode({'query': query, 'variables': variables}),
    );
    if (resp.statusCode != 200) {
      throw 'GitHub GraphQL request failed: '
          '${resp.statusCode} ${resp.reasonPhrase}\n${resp.body}';
    }
    final decoded = jsonDecode(resp.body) as Map<String, Object?>;
    final errors = decoded['errors'];
    if (errors != null) {
      throw 'GitHub GraphQL errors: ${jsonEncode(errors)}';
    }
    return decoded['data'] as Map<String, Object?>;
  }

  void close() => _client.close();
}

class _LinkedReference {
  final int number;
  final String state;
  final String repository;
  final int? milestoneNumber;
  final String? milestoneTitle;

  const _LinkedReference({
    required this.number,
    required this.state,
    required this.repository,
    required this.milestoneNumber,
    required this.milestoneTitle,
  });

  factory _LinkedReference.fromJson(Map<String, Object?> json) {
    final repo = json['repository'] as Map<String, Object?>;
    final milestone = json['milestone'] as Map<String, Object?>?;
    return _LinkedReference(
      number: json['number'] as int,
      state: json['state'] as String,
      repository: repo['nameWithOwner'] as String,
      milestoneNumber: milestone?['number'] as int?,
      milestoneTitle: milestone?['title'] as String?,
    );
  }
}

class _Contributor {
  final String login;
  final String url;

  const _Contributor({
    required this.login,
    required this.url,
  });

  factory _Contributor.fromJson(Map<String, Object?> json) {
    final login = json['login'] as String;
    return _Contributor(
      login: login,
      url: (json['url'] as String?) ?? 'https://github.com/$login',
    );
  }
}

class _MilestoneItem {
  final int number;
  final String title;
  final _Contributor? author;
  final Set<String> labels;
  final List<_LinkedReference> linkedReferences;

  const _MilestoneItem({
    required this.number,
    required this.title,
    required this.author,
    required this.labels,
    required this.linkedReferences,
  });

  factory _MilestoneItem.fromJson(
    Map<String, Object?> json, {
    required String referenceField,
  }) {
    final authorJson = json['author'] as Map<String, Object?>?;
    final labelNodes =
        ((json['labels'] as Map<String, Object?>)['nodes'] as List<Object?>)
            .cast<Map<String, Object?>>();
    final refNodes = ((json[referenceField] as Map<String, Object?>)['nodes']
            as List<Object?>)
        .cast<Map<String, Object?>>();
    return _MilestoneItem(
      number: json['number'] as int,
      title: json['title'] as String,
      author: authorJson != null ? _Contributor.fromJson(authorJson) : null,
      labels: {for (final l in labelNodes) l['name'] as String},
      linkedReferences: [
        for (final r in refNodes) _LinkedReference.fromJson(r),
      ],
    );
  }
}

class _ReleaseNoteEntry {
  final int primaryNumber;
  final List<int> numbers;
  final String title;
  final String primaryLabel;
  final List<_Contributor> contributors;

  const _ReleaseNoteEntry({
    required this.primaryNumber,
    required this.numbers,
    required this.title,
    required this.primaryLabel,
    required this.contributors,
  });
}
