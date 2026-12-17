import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;

/// GraphQL query fetching open milestones (number, title, and completion
/// percentage) for a repository.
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

/// GraphQL query searching open and closed milestones by title substring.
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

/// GraphQL query fetching a page of closed issues in a milestone along with
/// their labels and merged closing PR references.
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

/// GraphQL query fetching a page of merged pull requests in a milestone along
/// with their authors, labels, and closing issue references.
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

/// Resolves a GitHub personal access token from `GITHUB_TOKEN`, `GH_TOKEN`, or
/// `gh auth token`.
///
/// Throws if no non-empty token can be found.
String getGitHubToken() {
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

/// A GitHub repository milestone returned by the GraphQL API.
class Milestone {
  /// The repository-scoped milestone number used in API queries.
  final int number;

  /// The milestone display title (for example, `v3.150.0`).
  final String title;

  /// Completion percentage (`0` to `100`) used to pick the active milestone.
  final num progressPercentage;

  /// Creates a [Milestone].
  const Milestone({
    required this.number,
    required this.title,
    required this.progressPercentage,
  });

  /// Parses a [Milestone] from a GraphQL milestone node.
  factory Milestone.fromJson(Map<String, Object?> json) {
    return Milestone(
      number: json['number'] as int,
      title: json['title'] as String,
      progressPercentage: json['progressPercentage'] as num,
    );
  }
}

/// A GitHub account that authored a pull request.
class Contributor {
  /// The GitHub username.
  final String login;

  /// The profile URL for the contributor.
  final String url;

  /// Creates a [Contributor].
  const Contributor({
    required this.login,
    required this.url,
  });

  /// Parses a [Contributor] from a GraphQL `author` object.
  factory Contributor.fromJson(Map<String, Object?> json) {
    final login = json['login'] as String;
    return Contributor(
      login: login,
      url: (json['url'] as String?) ?? 'https://github.com/$login',
    );
  }
}

/// A closing link between an issue and a pull request.
class LinkedReference {
  /// The referenced issue or pull request number.
  final int number;

  /// The GitHub state (for example, `OPEN`, `CLOSED`, or `MERGED`).
  final String state;

  /// The `owner/name` of the repository containing the referenced item.
  final String repository;

  /// The milestone number on the referenced item, if assigned.
  final int? milestoneNumber;

  /// The milestone title on the referenced item, if assigned.
  final String? milestoneTitle;

  /// Creates a [LinkedReference].
  const LinkedReference({
    required this.number,
    required this.state,
    required this.repository,
    required this.milestoneNumber,
    required this.milestoneTitle,
  });

  /// Parses a [LinkedReference] from a GraphQL reference node.
  factory LinkedReference.fromJson(Map<String, Object?> json) {
    final repo = json['repository'] as Map<String, Object?>;
    final milestone = json['milestone'] as Map<String, Object?>?;
    return LinkedReference(
      number: json['number'] as int,
      state: json['state'] as String,
      repository: repo['nameWithOwner'] as String,
      milestoneNumber: milestone?['number'] as int?,
      milestoneTitle: milestone?['title'] as String?,
    );
  }
}

/// A closed issue or merged pull request within a GitHub milestone.
class MilestoneItem {
  /// The issue or pull request number.
  final int number;

  /// The issue or pull request title.
  final String title;

  /// The author of the pull request, or `null` for issues / deleted accounts.
  final Contributor? author;

  /// The set of label names applied to this item.
  final Set<String> labels;

  /// Closing references linking this item to PRs or issues.
  final List<LinkedReference> linkedReferences;

  /// Creates a [MilestoneItem].
  const MilestoneItem({
    required this.number,
    required this.title,
    required this.author,
    required this.labels,
    required this.linkedReferences,
  });

  /// Parses a [MilestoneItem] from a GraphQL issue or PR node, reading closing
  /// links from [referenceField].
  factory MilestoneItem.fromJson(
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
    return MilestoneItem(
      number: json['number'] as int,
      title: json['title'] as String,
      author: authorJson != null ? Contributor.fromJson(authorJson) : null,
      labels: {for (final l in labelNodes) l['name'] as String},
      linkedReferences: [
        for (final r in refNodes) LinkedReference.fromJson(r),
      ],
    );
  }
}

/// Client for querying GitHub milestones, issues, and pull requests via
/// GraphQL.
class GitHubClient {
  static final _endpoint = Uri.parse('https://api.github.com/graphql');

  /// The repository owner (for example, `Dart-Code`).
  final String owner;

  /// The repository name (for example, `Dart-Code`).
  final String name;

  final String _token;
  final http.Client _client = http.Client();

  /// Creates a [GitHubClient] targeting `[owner]/[name]` authenticated with
  /// [token].
  GitHubClient({
    required this.owner,
    required this.name,
    required String token,
  }) : _token = token;

  /// Selects either the milestone matching [title] (across open and closed
  /// milestones) or, if [title] is omitted, the open `v*` version milestone
  /// with the highest [Milestone.progressPercentage].
  Future<Milestone> getMilestone({String? title}) async {
    if (title != null) {
      final data = await _query(_searchMilestonesQuery, {
        'owner': owner,
        'name': name,
        'query': title,
      });
      final repository = data['repository'] as Map<String, Object?>;
      final milestones = repository['milestones'] as Map<String, Object?>;
      final nodes =
          (milestones['nodes'] as List<Object?>).cast<Map<String, Object?>>();
      final match = nodes.firstWhereOrNull((m) => m['title'] == title);
      if (match == null) {
        throw 'Milestone "$title" not found.';
      }
      return Milestone.fromJson(match);
    }

    final data = await _query(_openMilestonesQuery, {
      'owner': owner,
      'name': name,
    });
    final repository = data['repository'] as Map<String, Object?>;
    final milestones = repository['milestones'] as Map<String, Object?>;
    final nodes = (milestones['nodes'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .where((m) => (m['title'] as String).startsWith('v'))
        .map(Milestone.fromJson)
        .toList();
    if (nodes.isEmpty) {
      throw 'No open version milestones found.';
    }
    nodes.sort((a, b) {
      final progressCompare =
          b.progressPercentage.compareTo(a.progressPercentage);
      if (progressCompare != 0) return progressCompare;
      return a.number.compareTo(b.number);
    });
    return nodes.first;
  }

  /// Fetches all closed issues in [milestoneNumber] using cursor pagination.
  Future<List<MilestoneItem>> fetchClosedIssues(int milestoneNumber) {
    return _fetchMilestoneConnection(
      milestoneNumber: milestoneNumber,
      query: _milestoneIssuesQuery,
      connectionField: 'issues',
      referenceField: 'closedByPullRequestsReferences',
    );
  }

  /// Fetches all merged pull requests in [milestoneNumber] using cursor
  /// pagination.
  Future<List<MilestoneItem>> fetchMergedPullRequests(int milestoneNumber) {
    return _fetchMilestoneConnection(
      milestoneNumber: milestoneNumber,
      query: _milestonePullRequestsQuery,
      connectionField: 'pullRequests',
      referenceField: 'closingIssuesReferences',
    );
  }

  /// Closes the underlying HTTP client.
  void close() => _client.close();

  Future<List<MilestoneItem>> _fetchMilestoneConnection({
    required int milestoneNumber,
    required String query,
    required String connectionField,
    required String referenceField,
  }) async {
    final items = <MilestoneItem>[];
    String? cursor;

    while (true) {
      final data = await _query(query, {
        'owner': owner,
        'name': name,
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
        items.add(MilestoneItem.fromJson(node, referenceField: referenceField));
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

  Future<Map<String, Object?>> _query(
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
}
