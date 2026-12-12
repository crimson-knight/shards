# Contributing to Minecart

Thank you for helping. Minecart is the Crystal dependency manager (`minecart`, formerly `shards-alpha`); work targets the `alpha` branch. The `master` branch mirrors upstream `crystal-lang/shards` and takes no pull requests. Everyone, person or agent, follows the same steps below. Follow the [Code of Conduct](CODE_OF_CONDUCT.md).

This is the same contributor process as [Amber's](https://github.com/amberframework/amber/blob/v2-dev/.github/CONTRIBUTING.md): claim an issue, link it from your pull request, and a fresh reviewer applies the same criteria to every change.

## Before you start

Questions and early ideas go in an issue; open a change issue once there is a defect or an agreed change.

1. Every change starts from an issue. If none exists, open one in the shape below and wait for a maintainer to confirm it on the issue before opening a pull request. A typo or a broken link needs no issue: write `No issue: <why>` in the description.
2. Read the issue, every comment on it, and its linked pull requests. Search open pull requests for `#N`: `gh pr list -R crimson-knight/shards --search "#N"`.
3. If someone has claimed it, or an open pull request already fixes it, pick another issue, or ask on the issue whether they want help.
4. Do steps 2 and 3 again just before you open your pull request. Two people fixing one bug wastes both their time.

## How work is stated

An issue that someone with no history in the project can pick up is short, in this order:

1. **What is wrong:** the symptom a user would recognize, in two or three sentences. A bug adds steps to reproduce, the expected result, the actual result, and the versions.
2. **What we found:** a short list, each line with a file and line.
3. **The open question,** when there is one: in bold, on its own line, then one sentence on why it is the question.
4. **What done looks like:** checks a contributor can run, each a spec name or a command with its expected result. These checks are the test.
5. **One warning** for the trap, and **one note on scope.**

Everything else (links, logs, traces, evidence, decisions already made) goes in a `<details>` block at the end of the body, or in an attached file when it is long. Mark every type, method, file and command as code.

## Claiming and releasing work

Work moves through four states, and you read each one from the issue and its pull request: **Ready** (open, confirmed by a maintainer's comment, no assignee and no `claimed` label), **Claimed** (an assignee or the `claimed` label), **In review** (its pull request is open and no longer a draft) and **Done** (the pull request is merged).

- **Claim:** comment `/claim` on a line of its own on the issue. A workflow assigns you, adds the `claimed` label and replies. When someone else holds the issue, it says who and changes nothing. If the reply is missing, check the assignment, label and Actions log before retrying. A run may have been canceled or a GitHub request may have failed.
- **Show progress:** open a draft pull request with `Closes #N` at your first commit. It appears on the issue at once, so nobody starts the same work.
- **Release:** comment `/release` on a line of its own when you stop. The workflow removes you and drops the `claimed` label when the last holder leaves. Maintainers with write access can explicitly release all holders with `/release-all`. Your branch stays, and the next person may build on it with credit.
- **A claim gone quiet:** ask on the issue whether the holder is still working on it. A maintainer may release a claim after an unanswered question in public. Nobody takes over a claim without that question asked first.

## What the pull request check does

The check **Contributor process (pull request)** runs on every pull request, on every push and on every edit of the description. It is red until the description links an issue with `Closes #N`, `Fixes #N`, `Resolves #N` or `Part of #N`, and every linked issue is open, carries the `claimed` label and lists you as an assignee. `No issue: <why>` passes it for a typo or a broken link, and a reviewer judges the reason. Bots are exempt. A red check is the fix list: it names each problem.

## How review works

Every pull request is reviewed by a fresh reviewer who did not write it, whoever wrote the change. The review states the commit it read, a verdict (APPROVED or NEEDS CHANGES) and each finding as MAJOR or MINOR. A re-review judges each MAJOR again against the new commits.

**MAJOR** (the pull request does not merge until it is fixed):

- A failing or missing CI check; CI on the pull request is the proof, and a result that ran only on the author's machine counts as unverified.
- Something listed under "What done looks like" on the issue that the change does not do.
- A claim in the description that the diff contradicts.
- Work that can get stuck with no recovery: a job, fiber or connection that can stop without reaching success or a visible failure.
- A change to a public method, setting or default with no upgrade note.
- A missing boundary test: for each new or changed behavior, specs for the smallest valid value, the largest valid value and one step outside each, with the specific error asserted.
- A deleted, skipped or loosened spec without a reason and a same-layer replacement.
- An unpinned dependency, or a CI action not pinned to a full commit SHA.
- `shard.yml` holding anything but package facts.

**MINOR** (fix it in this pull request or file an issue for it): wording of doc comments and messages, and style the formatter does not decide.

## Style

- [Crystal coding style](https://crystal-lang.org/reference/latest/conventions/coding_style.html), enforced by `crystal-alpha tool format --check src spec`.
- Unit specs live in `spec/unit/`, integration specs in `spec/integration/`; `make test_unit` and `make test_integration` run them.
- A release changes the version in `VERSION` only, then `ruby scripts/version_references.rb write`; CI checks every reference.

## Pull request inputs

Under `## Issue`, write `Closes #N` or `Part of #N` for each of up to ten distinct issues in this repository. For a typo or broken link, use `No issue:` followed by at least three words on the same line. A reason never overrides a linked issue in that section. Bots are exempt.

Use one command per comment. Retry `/claim` if assignment succeeds but the label is missing. A holder's `/release` removes only their assignment. Only a maintainer with write access can use `/release-all` to release everyone. Check current ownership before retrying an interrupted command.

Run `node --test .github/contributor.test.cjs` from the repository root with Node.js and Ruby to exercise both workflow scripts against simulated GitHub responses.
