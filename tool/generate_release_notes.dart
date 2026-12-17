import 'dart:io';

import 'package:path/path.dart' as path;

import 'lib/github.dart';
import 'lib/release_notes.dart';

const _repoOwner = 'Dart-Code';
const _repoName = 'Dart-Code';
const _repoFullName = '$_repoOwner/$_repoName';
const _excludedContributors = {'dantup', 'dantupbot'};

Future<void> main(List<String> args) async {
  if (args.length > 1) {
    throw 'Usage: dart run tool/generate_release_notes.dart [milestone-title]';
  }

  Directory.current = path.dirname(Platform.script.toFilePath());

  final client = GitHubClient(
    owner: _repoOwner,
    name: _repoName,
    token: getGitHubToken(),
  );

  try {
    final milestone =
        await client.getMilestone(title: args.isEmpty ? null : args.first);
    final outputFile = _getOutputFile(milestone.title);
    print('Writing release notes for ${milestone.title} to $outputFile');

    final issues = await client.fetchClosedIssues(milestone.number);
    final pullRequests = await client.fetchMergedPullRequests(milestone.number);

    final result = combineMilestoneItems(
      milestone: milestone,
      issues: issues,
      pullRequests: pullRequests,
      repoFullName: _repoFullName,
      excludedContributors: _excludedContributors,
    );

    final markdown = renderReleaseNotes(
      milestone: milestone,
      entries: result.entries,
      date: DateTime.now(),
      repoFullName: _repoFullName,
    );

    outputFile.writeAsStringSync(markdown);
    print('Done!');
    print('');

    for (final warning in result.warnings) {
      stderr.writeln(warning);
    }
    stderr.writeln(
        "Don't forget to review the relies-on-sdk-changes issues for items shipped in a recent stable release!");
  } finally {
    client.close();
  }
}

File _getOutputFile(String milestoneTitle) {
  final majorMinorVersion =
      milestoneTitle.replaceAll('v', '').split('.').take(2).join('.');
  final relativePath = path.join('..', '_releases', 'v$majorMinorVersion.md');
  return File(path.normalize(path.absolute(relativePath)));
}
