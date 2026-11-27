# Git — Interview Concepts

**How to use:** Say the bold one-liner first. Then show you understand the **object model**, because almost every tricky Git question (reset, rebase, reflog, recovery) becomes easy once you think in terms of commits as immutable snapshots and branches as movable pointers.

## Table of Contents
1. [Basics](#basics) — Q1–Q20
2. [Intermediate](#intermediate) — Q21–Q46
3. [Advanced / Tricky](#advanced--tricky) — Q47–Q66

---

## Basics

### Q1. What is Git, and how is it different from centralized VCS like SVN?
**Level:** Basic

**Git is a distributed version control system. Every clone holds the full history, so commits, branches, diffs and logs work offline, and there is no single point of failure. SVN is centralized: history lives on the server and commits require a connection.**

Git stores **snapshots** (content-addressed objects), not file deltas as its mental model (packfiles delta-compress internally).

> **Follow-up trap:** "If everyone has a full copy, is your Git host your backup?" — Partly. Local clones lack other people's unpushed branches, and the host also holds PRs, issues and settings. Back up the host itself.

### Q2. What are the three areas / states in Git?
**Level:** Basic

**Working directory (your files), staging area / index (what goes into the next commit) and repository (`.git`, the committed history). File states: untracked, modified, staged, committed.**

```bash
git status
git add file          # working -> index
git commit -m "msg"   # index -> repo
git diff              # working vs index
git diff --staged     # index vs HEAD
```

> **Follow-up trap:** "Why have a staging area at all?" — It lets you craft atomic commits from a messy working tree (`git add -p` to stage hunks).

### Q3. What is a commit?
**Level:** Basic

**A commit is an immutable object pointing to one tree (the full snapshot), its parent commit(s), the author and committer (name, email, timestamp) and a message. Its ID is the hash of that content.**

```bash
git cat-file -p HEAD
# tree 9bc1...
# parent 4e2a...
# author ...
# committer ...
```

> **Follow-up trap:** "If you change only the commit message, is it the same commit?" — No. It gets a new hash, which is why amend and rebase "rewrite history".

### Q4. What is a branch? What is HEAD?
**Level:** Basic

**A branch is just a movable pointer (a 41-byte file in `.git/refs/heads/`) to a commit. HEAD points to the current branch (or directly to a commit in "detached HEAD" state).**

```bash
cat .git/HEAD              # ref: refs/heads/main
cat .git/refs/heads/main   # <commit sha>
git branch feature; git switch feature   # or git checkout -b feature
```

> **Follow-up trap:** "What is detached HEAD and is it dangerous?" — HEAD points at a commit, not a branch (e.g. after `git checkout <sha>` or a tag). New commits there aren't on any branch and become unreachable when you switch away. Recover them via reflog, or create a branch first (`git switch -c fix`).

### Q5. `git fetch` vs `git pull`?
**Level:** Basic

**`fetch` downloads new objects and updates remote-tracking branches (`origin/main`) without touching your work. `pull` = fetch + merge (or rebase, if configured) into the current branch.**

```bash
git fetch origin
git log main..origin/main      # what's new upstream
git pull --rebase
git config --global pull.rebase true   # or pull.ff only
```

> **Follow-up trap:** "Why do many teams set `pull.ff=only` or `pull.rebase=true`?" — To avoid accidental "Merge branch 'main' of ..." noise commits.

### Q6. What is `origin` and what are remote-tracking branches?
**Level:** Basic

**`origin` is the default name of the remote you cloned from. Remote-tracking branches (`origin/main`) are read-only local snapshots of where the remote branches were at your last fetch.**

```bash
git remote -v
git branch -vv               # shows upstream and ahead/behind
git push -u origin feature   # set upstream
```

> **Follow-up trap:** "`git branch -vv` says you're up to date, but the remote has new commits." — It compares against `origin/main` as of the **last fetch**. Run `git fetch` first.

### Q7. What does `.gitignore` do? Does it untrack existing files?
**Level:** Basic

**`.gitignore` tells Git not to show untracked files matching its patterns. It does **not** affect files already tracked.**

```gitignore
*.log
node_modules/
.env
!.env.example
/build        # only at repo root
**/tmp/
```

```bash
git rm --cached .env           # stop tracking, keep the local file
git check-ignore -v path       # which rule ignores this?
```

Other layers: `.git/info/exclude` (local only) and the global `core.excludesFile`.

> **Follow-up trap:** "You added `.env` to .gitignore after committing it. Is it safe now?" — No. It is still in history and on the remote. Treat the secret as leaked and rotate it (Q50).

### Q8. What is a merge conflict and how do you resolve it?
**Level:** Basic

**A conflict happens when both sides changed the same lines (or one side modified and the other deleted a file) and Git can't decide automatically. Edit the conflict markers, then `git add` and continue.**

```text
<<<<<<< HEAD
timeout: 30
=======
timeout: 60
>>>>>>> feature
```

```bash
git status                     # lists unmerged paths
# edit, then
git add config.yml
git commit                     # (merge) or git rebase --continue
git merge --abort              # bail out
git checkout --ours/--theirs file
```

> **Follow-up trap:** "During a **rebase**, what do `--ours` and `--theirs` mean?" — They're reversed from intuition. In a rebase, "ours" is the branch being rebased **onto** (upstream) and "theirs" is your commit being replayed.

### Q9. What is `git stash`?
**Level:** Basic

**Stash saves uncommitted changes onto a stack and cleans the working tree, so you can switch context and reapply later.**

```bash
git stash push -m "wip login" -u   # -u includes untracked
git stash list
git stash show -p stash@{1}
git stash pop        # apply + drop
git stash apply      # apply, keep in stack
git stash branch fix stash@{0}     # new branch from stash
```

> **Follow-up trap:** "You accidentally dropped a stash. Recoverable?" — Usually yes. Stashes are commits. Find dangling ones with `git fsck --unreachable | grep commit`, then `git stash apply <sha>`.

### Q10. What is a tag? Lightweight vs annotated?
**Level:** Basic

**A tag is a fixed pointer to a commit, used for releases. A lightweight tag is just a ref. An annotated tag is a full object with tagger, date, message and optional signature, and it's what you should use for releases.**

```bash
git tag -a v1.4.0 -m "Release 1.4.0"
git push origin v1.4.0       # tags are not pushed by default
git push --follow-tags
git tag -d v1.4.0; git push origin :refs/tags/v1.4.0   # delete remote
```

> **Follow-up trap:** "Should you move a release tag after publishing?" — No. Consumers and caches have the old one. Cut a new version (v1.4.1).

### Q11. `git log` tricks you actually use?
**Level:** Basic

```bash
git log --oneline --graph --decorate --all
git log -p path/file            # history with diffs
git log -S "functionName"       # pickaxe: commits adding/removing the string
git log -G "regex"
git log --author="alice" --since="2 weeks ago"
git log main..feature           # commits in feature not in main
git log --follow file           # across renames
git blame -L 10,30 file
git show <sha>
```

**`git log` with `--oneline --graph`, range syntax (`a..b`), pickaxe search (`-S`) and `blame` covers most history investigations.**

> **Follow-up trap:** "`a..b` vs `a...b`?" — `a..b` = commits reachable from b but not a. `a...b` = the symmetric difference (in either one, not both). In `git diff`, `a...b` means "diff from the merge base of a and b to b", which is what PRs show.

### Q12. `git diff` variants?
**Level:** Basic

```bash
git diff                 # unstaged
git diff --staged        # staged vs HEAD
git diff HEAD            # all changes vs HEAD
git diff main...feature  # what the PR introduces
git diff --stat; git diff --name-only HEAD~3
```

**`git diff` compares the working tree, index and commits. `main...feature` shows only what the feature branch added since diverging.**

> **Follow-up trap:** "How do you list files changed in the last commit for a CI path filter?" — `git diff --name-only HEAD~1 HEAD`. In CI with a shallow clone, you may need `fetch-depth: 0` or to fetch the base ref.

### Q13. What does `git commit --amend` do?
**Level:** Basic

**It replaces the last commit with a new one (new hash) containing the current index and/or a new message.**

```bash
git add forgotten.txt; git commit --amend --no-edit
```

> **Follow-up trap:** "You amended a commit you'd already pushed." — Now you need `git push --force-with-lease`, which disrupts anyone who pulled it. Don't amend shared commits.

### Q14. What is `git clone --depth 1`? Why use it in CI?
**Level:** Basic

**A shallow clone fetches only recent history, which is faster and smaller. Good for builds. It breaks tools that need history: `git describe`, changelog generation, diffing against the base branch, some versioning tools.**

GitHub Actions `actions/checkout` defaults to `fetch-depth: 1`. Set `fetch-depth: 0` for full history.

> **Follow-up trap:** "What is a partial / blobless clone?" — `git clone --filter=blob:none` gets all commits and trees but fetches file contents on demand. Good for huge monorepos and keeps history usable.

### Q15. What is `HEAD~1` vs `HEAD^1` vs `HEAD^2`?
**Level:** Basic

**`~n` follows first parents n generations back. `^n` selects the nth parent of a merge commit. `HEAD~1` == `HEAD^`. `HEAD^2` is the second parent (the merged-in branch).**

> **Follow-up trap:** "`HEAD~2` vs `HEAD^^`?" — The same: the first parent's first parent.

### Q16. How do you undo changes to a file in the working directory?
**Level:** Basic

```bash
git restore file                 # discard unstaged changes (was: git checkout -- file)
git restore --staged file        # unstage (was: git reset HEAD file)
git restore --source=HEAD~2 file # get version from 2 commits ago
git clean -fdn                   # preview removal of untracked files; -f to do it
```

**Use `git restore` to discard working-tree changes or unstage, and `git clean` for untracked files.**

> **Follow-up trap:** "Can reflog recover discarded uncommitted changes?" — No. Reflog only tracks refs and commits. Uncommitted work discarded with `restore` or `reset --hard` is gone, unless it was staged (then `git fsck --lost-found` may find the blobs).

### Q17. What is a fast-forward merge?
**Level:** Basic

**If the target branch hasn't diverged (its tip is an ancestor of the source), Git just moves the pointer forward. No merge commit is created.**

```bash
git merge --ff-only feature    # fail if not fast-forwardable
git merge --no-ff feature      # force a merge commit to record the branch
```

> **Follow-up trap:** "Why would anyone use `--no-ff`?" — To preserve a visible grouping of feature commits in history and make it easy to revert a whole feature (`git revert -m 1 <merge>`).

### Q18. What does `git config` scope mean? Name useful settings.
**Level:** Basic

**Config has three levels: system (`/etc/gitconfig`), global (`~/.gitconfig`) and local (`.git/config`). The most specific wins.**

```bash
git config --global user.name "Name"; git config --global user.email "me@x.com"
git config --global init.defaultBranch main
git config --global core.autocrlf input      # Linux/mac; 'true' on Windows
git config --global rerere.enabled true
git config --global push.autoSetupRemote true
git config --list --show-origin
```

> **Follow-up trap:** "Shell scripts break with `\r: command not found` after cloning on Windows." — CRLF conversion. Add `.gitattributes` with `*.sh text eol=lf`.

### Q19. What's the difference between `git rm`, `git rm --cached`, and deleting a file?
**Level:** Basic

**`git rm` deletes the file and stages the deletion. `--cached` stages the deletion but keeps the file on disk (untrack it). A plain `rm` deletes the file, and you still need `git add` to stage it.**

> **Follow-up trap:** "Does `git rm` remove the file from history?" — No. Only from the next commit onward.

### Q20. What is a pull request / merge request?
**Level:** Basic

**A PR is a platform feature (GitHub/Azure DevOps/GitLab), not a Git feature. It proposes merging one branch into another, with code review, discussion, CI checks and policies before the merge.**

> **Follow-up trap:** "What does a PR show — diff against main's tip?" — Against the **merge base** (three-dot diff), so changes that landed on main after you branched don't appear.

---

## Intermediate

### Q21. Explain Git internals: blobs, trees, commits, tags.
**Level:** Intermediate

**Git is a content-addressed object store. **Blob** = file contents (no name). **Tree** = a directory listing mapping names and modes to blobs and subtrees. **Commit** = a tree plus parents plus metadata. **Annotated tag** = a pointer to an object with metadata. Each object's ID is the hash of its type, size and content.**

```bash
echo "hi" | git hash-object --stdin
git cat-file -t <sha>      # type
git cat-file -p HEAD^{tree}
git ls-tree -r HEAD
ls .git/objects/
```

Identical file contents are stored once (dedup). Renames are not recorded; Git detects them heuristically by similarity.

> **Follow-up trap:** "SHA-1 is broken — is Git insecure?" — Git uses hardened SHA-1 (collision detection, after SHAttered), and supports SHA-256 repos (`git init --object-format=sha256`), though hosting support is still limited. Also, signed commits/tags rather than hashes are what prove authorship.

### Q22. What are packfiles and `git gc`?
**Level:** Intermediate

**Loose objects are periodically compressed into packfiles with delta compression. `git gc` packs objects and prunes unreachable ones older than the expiry (reflog entries default to 90 days, unreachable ones to 30 days).**

> **Follow-up trap:** "Does deleting a branch delete its commits immediately?" — No. They stay reachable via reflog until expiry and gc. That's what makes recovery possible.

### Q23. Merge vs rebase?
**Level:** Intermediate

**Merge combines histories by creating a merge commit with two parents. It is non-destructive and preserves true history. Rebase replays your commits on top of another base, creating **new commits** and a linear history, but it rewrites history.**

```
Before:    A---B---C main
                \
                 D---E feature

merge:     A---B---C-------M main
                \         /
                 D-------E

rebase:    A---B---C---D'---E' feature
```

| | Merge | Rebase |
|---|---|---|
| History | True, branched | Linear, rewritten |
| Safe on shared branches | Yes | No |
| Conflicts | Once | Possibly per replayed commit |
| Bisect/readability | Noisier | Cleaner |

> **Follow-up trap:** "The golden rule?" — Never rebase commits others have based work on (public/shared branches). Rebase your **local/feature** branch onto main. Merge into shared branches.

### Q24. What is interactive rebase and what can it do?
**Level:** Intermediate

**`git rebase -i <base>` lets you edit a series of commits: reorder, `squash`/`fixup` (combine), `reword` (message), `edit` (amend content), `drop`.**

```bash
git rebase -i HEAD~4
git commit --fixup=<sha>; git rebase -i --autosquash main
git rebase --continue | --skip | --abort
```

> **Follow-up trap:** "You rebased, messed up and want the old branch back." — `git reflog` → find the pre-rebase entry (`HEAD@{5}` or "rebase (start)") → `git reset --hard HEAD@{5}`. Also `ORIG_HEAD` is set before rebase/merge/reset.

### Q25. What is squash merging? Pros and cons?
**Level:** Intermediate

**A squash merge collapses all PR commits into one commit on the target. The history is one commit per PR, which is clean and easy to revert. The cons: you lose granular commit history, and the source branch isn't an ancestor afterwards, so Git doesn't know it was merged.**

> **Follow-up trap:** "After a squash merge you keep working on the same branch and open another PR — conflicts everywhere." — The original commits aren't in main's ancestry. Start a new branch from updated main, or rebase with `--onto`.

### Q26. What is cherry-pick? When is it appropriate?
**Level:** Intermediate

**`git cherry-pick <sha>` applies the changes introduced by a specific commit onto the current branch as a new commit. Typical use: backporting a hotfix to a release branch.**

```bash
git switch release/1.4
git cherry-pick -x a1b2c3d      # -x records "cherry picked from"
git cherry-pick A..B            # range (excludes A)
git cherry-pick -m 1 <merge>    # pick a merge commit relative to parent 1
```

> **Follow-up trap:** "Downsides?" — It duplicates changes with different hashes, so a later merge of both branches can cause confusing conflicts or double changes. Prefer fixing on main and cherry-picking **down** to release branches consistently.

### Q27. `git reset --soft` vs `--mixed` vs `--hard`?
**Level:** Intermediate

**All three move the current branch pointer to the target commit. `--soft` keeps the index and working tree (changes appear staged). `--mixed` (default) resets the index but keeps the working tree (changes appear unstaged). `--hard` resets the index **and** working tree, discarding changes.**

| Mode | Branch ref | Index | Working dir |
|---|---|---|---|
| `--soft` | moved | kept | kept |
| `--mixed` | moved | reset | kept |
| `--hard` | moved | reset | reset (destructive) |

```bash
git reset --soft HEAD~3      # squash last 3 commits into one: then git commit
git reset HEAD~1             # undo commit, keep changes unstaged
git reset --hard origin/main # throw away local commits and changes
```

> **Follow-up trap:** "You ran `reset --hard HEAD~2` by mistake. Recover?" — The commits are still in the reflog: `git reset --hard HEAD@{1}`. **Uncommitted** changes destroyed by `--hard` are not recoverable from reflog.

### Q28. `git reset` vs `git revert`?
**Level:** Intermediate

**`reset` moves the branch pointer back, rewriting history. Use it only on local or unshared commits. `revert` creates a **new** commit that undoes a previous commit's changes, preserving history. Use it on shared branches like main.**

```bash
git revert <sha>
git revert -m 1 <merge-sha>   # revert a merge, keeping parent 1 (mainline)
git revert --no-commit A..B   # revert range as one commit
```

> **Follow-up trap:** "You reverted a merged feature; now you want to re-merge the fixed branch, but Git says 'already up to date' or drops changes." — The original commits are still in history, and the revert canceled them. **Revert the revert** first, then merge the fixes.

### Q29. What is the reflog and how do you use it for recovery?
**Level:** Intermediate

**The reflog is a local, per-repo log of where HEAD and each branch pointed over time, including after reset, rebase, amend and checkout. It's your undo history for committed work. Default expiry is 90 days (30 for unreachable entries).**

```bash
git reflog
# a1b2c3d HEAD@{0}: reset: moving to HEAD~3
# 9f8e7d6 HEAD@{1}: commit: add payment retries
git branch recovered 9f8e7d6     # or git reset --hard HEAD@{1}
git reflog show feature
```

Recover a **deleted branch**: `git reflog` → find its last commit → `git branch name <sha>`.

> **Follow-up trap:** "Is the reflog pushed to the remote?" — No, it's local only. A fresh clone has none. On the server side, GitHub/Azure DevOps can sometimes restore force-pushed refs via support or the API, and orgs can protect against it with branch protection.

### Q30. `git push --force` vs `--force-with-lease`?
**Level:** Intermediate

**`--force` overwrites the remote branch unconditionally, which can wipe teammates' commits. `--force-with-lease` only overwrites if the remote is still where your remote-tracking ref says it is. It fails if someone else pushed in the meantime.**

> **Follow-up trap:** "Can `--force-with-lease` still clobber work?" — Yes, if you ran `git fetch` (which updates `origin/branch`) without integrating the new commits. The lease then matches. Use `--force-with-lease=branch:<expected-sha>` or `--force-if-includes` (Git 2.30+).

### Q31. Explain GitFlow.
**Level:** Intermediate

**GitFlow uses long-lived `main` (production releases) and `develop` (integration), plus short-lived `feature/*` (from develop), `release/*` (stabilisation, merged to main and develop) and `hotfix/*` (from main, merged to both).**

Fits: versioned/shipped software with scheduled releases and multiple supported versions (mobile apps, on-prem products).

> **Follow-up trap:** "Why is GitFlow often discouraged for web services with CD?" — Long-lived branches mean big merges, delayed integration, slow feedback and merge hell. It conflicts with continuous delivery. Even its author added a note recommending simpler flows for continuously delivered software.

### Q32. Explain trunk-based development.
**Level:** Intermediate

**Everyone integrates small changes into `main` (trunk) at least daily, via very short-lived branches/PRs (hours to 1–2 days). Main is always releasable. Incomplete features hide behind **feature flags**. Releases are cut from trunk (tags or release branches when needed).**

Requires: strong automated tests in CI, fast pipelines, feature flags, and branch protection with required checks.

> **Follow-up trap:** "How do you ship half-built features without breaking prod?" — Feature flags (LaunchDarkly, Unleash, Azure App Configuration), dark launches and branch-by-abstraction. Deploy ≠ release.

### Q33. GitFlow vs GitHub Flow vs trunk-based — which would you choose?
**Level:** Intermediate

| | GitFlow | GitHub Flow | Trunk-based |
|---|---|---|---|
| Long-lived branches | main + develop | main only | main only |
| Branch lifetime | Days–weeks | Days | Hours–1 day |
| Release | release branches | deploy on merge | continuous, flags |
| Best for | Versioned products | Web apps, small teams | High-velocity CD, DORA elite |

**For microservices with CI/CD, choose trunk-based (or GitHub Flow) with feature flags. Choose GitFlow only when you must maintain multiple released versions.**

> **Follow-up trap:** "How does branching relate to DORA metrics?" — Short-lived branches improve lead time and deployment frequency, and smaller changes lower the change failure rate.

### Q34. How do you handle hotfixes in trunk-based development?
**Level:** Intermediate

**Fix on main first (with a test), deploy via the normal pipeline. If production runs from a release branch or tag, cherry-pick the fix onto it and tag a patch release.**

> **Follow-up trap:** "Why not fix on the release branch and merge back?" — It's easy to forget the merge back, and then the bug reappears in the next release (regression). "Fix upstream first" prevents that.

### Q35. What are Git hooks? Client vs server side.
**Level:** Intermediate

**Hooks are scripts in `.git/hooks/` that run on events. Client-side: `pre-commit`, `commit-msg`, `pre-push`. Server-side: `pre-receive`, `update`, `post-receive`. Client hooks aren't versioned or enforced. Share them with the `pre-commit` framework or Husky, and enforce in CI.**

```yaml
# .pre-commit-config.yaml
repos:
- repo: https://github.com/gitleaks/gitleaks
  rev: v8.21.2
  hooks: [{ id: gitleaks }]
- repo: https://github.com/antonbabenko/pre-commit-terraform
  rev: v1.96.1
  hooks: [{ id: terraform_fmt }, { id: terraform_validate }]
```

```bash
pre-commit install
git config core.hooksPath .githooks    # versioned hooks dir
```

> **Follow-up trap:** "Can you rely on a pre-commit hook to stop secrets?" — No. Anyone can skip it with `--no-verify` or never install it. Enforce server-side: GitHub push protection / secret scanning, Azure DevOps Advanced Security, plus a CI scan.

### Q36. What are Git submodules? Problems with them?
**Level:** Intermediate

**A submodule embeds another repo at a **specific commit** inside your repo (recorded in `.gitmodules` plus a gitlink entry).**

```bash
git submodule add https://github.com/org/lib libs/lib
git clone --recurse-submodules <url>
git submodule update --init --recursive
git submodule update --remote       # move to latest of tracked branch
```

Pains: people forget `--recurse-submodules` and get empty dirs, detached HEAD inside submodules, CI needs credentials for each submodule, and updates need two commits.

> **Follow-up trap:** "Alternatives?" — Package managers (versioned artifacts), `git subtree`, a monorepo, or Terraform module sources pinned by `?ref=v1.2.0`.

### Q37. Submodule vs subtree?
**Level:** Intermediate

**A submodule is a pointer to an external repo commit, kept separate. A subtree copies the external repo's content (and optionally its history) into a subdirectory of your repo. Consumers need no special commands, but pushing changes upstream is clunkier.**

> **Follow-up trap:** "Which is easier for consumers?" — Subtree. It's just files.

### Q38. How do you resolve conflicts efficiently on large teams?
**Level:** Intermediate

**Prevent them with small, short-lived PRs and frequent rebasing/merging of main. Use tools: `git mergetool`, `rerere` (reuse recorded resolution), `git diff --check`, and code owners for generated or lock files.**

```bash
git config --global rerere.enabled true
git config --global merge.conflictstyle zdiff3   # shows the base version too
```

> **Follow-up trap:** "Lock files (package-lock.json) conflict constantly." — Don't hand-merge. Take one side, then regenerate (`npm install`) and commit.

### Q39. What is `git bisect`?
**Level:** Intermediate

**Bisect binary-searches history to find the commit that introduced a bug. It needs log₂(n) steps (about 10 for 1,000 commits).**

```bash
git bisect start
git bisect bad                 # current is broken
git bisect good v1.3.0         # this worked
# test, then mark each: git bisect good | git bisect bad
git bisect run ./test.sh       # automate: exit 0 good, 1-127 bad, 125 skip
git bisect reset
```

> **Follow-up trap:** "What makes bisect fail or become painful?" — Commits that don't build (use `git bisect skip` / exit 125) and huge squash commits. That's an argument for small, atomic commits that each build.

### Q40. What are branch protection rules / branch policies?
**Level:** Intermediate

**Server-side rules on important branches: require PRs, a minimum number of reviewers, CODEOWNERS approval, passing status checks, up-to-date branches, signed commits, linear history, no force pushes or deletion. GitHub has rulesets; Azure DevOps has branch policies.**

> **Follow-up trap:** "Admins can bypass protections — is that a risk?" — Yes. Apply rules to admins and use rulesets with a narrow bypass list. Audit bypass events.

### Q41. What is CODEOWNERS?
**Level:** Intermediate

**A file (`.github/CODEOWNERS`, or Azure DevOps required reviewers by path) mapping path patterns to owners who are auto-requested for review, and required approvers when protection requires code owner review.**

```
*                     @org/platform
/terraform/           @org/infra
/charts/payments/     @org/payments-team
```

The last matching pattern wins.

> **Follow-up trap:** "Someone edits CODEOWNERS to remove the security team's ownership." — Protect CODEOWNERS itself by owning `/.github/CODEOWNERS` with a restricted team.

### Q42. Describe a good PR workflow.
**Level:** Intermediate

**Branch from up-to-date main → small, focused commits → push → open the PR with context (what/why/how tested, linked issue) → CI runs build, test, lint and security scans → reviews and CODEOWNERS → address feedback → rebase or update → squash/merge per team policy → delete the branch → deploy via the pipeline.**

Good PR hygiene: under about 400 lines of diff, one concern per PR, Conventional Commits messages (`feat:`, `fix:`) for automated changelogs and semver, draft PRs for early feedback.

> **Follow-up trap:** "PR CI passes, but main breaks after merging two green PRs." — Semantic conflict: each PR was tested against an older main. Fix it with "require branch up to date" or, better, a **merge queue** (GitHub merge queue) that tests the combined result before merging.

### Q43. How do you write a good commit message?
**Level:** Intermediate

**A short imperative subject (≤ 50–72 chars), a blank line, then a body explaining **why**, not just what. Reference issues. Conventional Commits enable automation.**

```
fix(payments): retry idempotently on gateway 503

Gateway returns 503 during failover. Retries now reuse the
idempotency key so customers are not double-charged.

Refs: PAY-142
```

> **Follow-up trap:** "Why does it matter?" — `git blame` and `bisect` become useful, and you get automated release notes and semantic version bumps (semantic-release, release-please).

### Q44. How do you version releases with Git tags in CI/CD?
**Level:** Intermediate

**Tag releases with SemVer (`vMAJOR.MINOR.PATCH`), have the pipeline trigger on tag push to build immutable artifacts tagged with the version **and** the commit SHA, and generate the changelog from commits.**

```bash
git describe --tags --always    # v1.4.0-3-g9f8e7d6 (3 commits after tag)
```

> **Follow-up trap:** "Why tag Docker images with the git SHA rather than `latest`?" — Traceability (image → exact source), immutability and reliable rollbacks. `latest` is ambiguous and breaks GitOps diffing.

### Q45. How do you handle large files / binaries in Git?
**Level:** Intermediate

**Don't commit them to plain Git, because history bloats forever. Use Git LFS (pointer files in Git, content in LFS storage) or keep artifacts in an artifact registry or object storage.**

```bash
git lfs install; git lfs track "*.psd"; git add .gitattributes
```

> **Follow-up trap:** "Someone already committed a 2GB file." — Removing it from the latest commit doesn't shrink the repo. Rewrite history (`git filter-repo --strip-blobs-bigger-than 100M`) and force-push in coordination with everyone.

### Q46. What is `git worktree`?
**Level:** Intermediate

**Worktrees let you check out multiple branches simultaneously in separate directories that share one `.git` object store. Useful for reviewing a hotfix without stashing your current work.**

```bash
git worktree add ../hotfix release/1.4
git worktree list; git worktree remove ../hotfix
```

> **Follow-up trap:** "Can two worktrees have the same branch checked out?" — No. Git prevents it to avoid conflicting updates.

---

## Advanced / Tricky

### Q47. What exactly happens during `git rebase main`?
**Level:** Advanced

**Git finds the merge base of your branch and main, saves your branch's commits since then as patches, resets your branch to main's tip, and replays each patch, creating new commits with new hashes. Conflicts stop the replay per commit. When done, the branch ref moves to the last new commit, and `ORIG_HEAD` holds the old tip.**

> **Follow-up trap:** "What does `git rebase --onto` do?" — It transplants a range: `git rebase --onto main featureA featureB` takes the commits in featureB that aren't in featureA and replays them onto main. Use it when your branch was based on another feature branch that got squash-merged.

### Q48. Merge strategies: ort, recursive, octopus, ours.
**Level:** Advanced

**`ort` is the default 3-way strategy since Git 2.34 (it replaced `recursive`) and is faster with better rename handling. `octopus` merges more than 2 branches when there are no conflicts. The `-s ours` **strategy** records a merge but keeps our tree entirely. That differs from the `-X ours` **option**, which only prefers our side on conflicting hunks.**

> **Follow-up trap:** "What is a 3-way merge?" — It compares both tips against their common ancestor (the merge base). A change on only one side is taken automatically. Changes to the same region on both sides conflict.

### Q49. How do you find which branches contain a commit, and whether a branch is merged?
**Level:** Advanced

```bash
git branch -a --contains <sha>
git branch --merged main         # safe to delete
git branch --no-merged main
git merge-base --is-ancestor <sha> main && echo yes
git log --cherry-pick --oneline main...feature   # ignore equivalent patches
```

**`--contains` and `--merged` answer ancestry questions. For squash/cherry-picked work, use patch-equivalence (`git cherry`, `--cherry-pick`) because hashes differ.**

> **Follow-up trap:** "`--merged` doesn't list a branch you squash-merged." — Correct. Squash creates a new commit, so the branch isn't an ancestor.

### Q50. A secret (AWS key) was committed and pushed. What do you do?
**Level:** Advanced

**First **revoke/rotate the secret immediately**, since you must assume it's compromised (bots scrape GitHub within minutes). Then check for misuse in audit logs, then purge it from history, force-push, and prevent recurrence.**

1. **Rotate**: deactivate the IAM key / regenerate the Azure key / revoke the token. This is the only real fix.
2. **Investigate**: CloudTrail / Azure Activity Log for use of the key. Check for new IAM users and unexpected EC2 (crypto-mining).
3. **Purge history**:
   ```bash
   # git-filter-repo (recommended; filter-branch is deprecated)
   git clone --mirror git@github.com:org/repo.git
   cd repo.git
   git filter-repo --replace-text ../replacements.txt   # lines like: AKIA...==>REDACTED
   # or remove a whole file:  git filter-repo --path config/secrets.yml --invert-paths
   git push --force --mirror
   # BFG alternative:
   bfg --replace-text replacements.txt repo.git && git reflog expire --expire=now --all && git gc --prune=now --aggressive
   ```
4. **Coordinate**: everyone re-clones (old clones would reintroduce it). Ask GitHub support to purge cached views and PR refs. Forks still contain it.
5. **Prevent**: GitHub secret scanning **push protection**, gitleaks/trufflehog in pre-commit and CI, `.gitignore`, secrets in Key Vault / Secrets Manager, and **OIDC federation** instead of static cloud keys in CI.

> **Follow-up trap:** "Isn't deleting the file in a new commit enough?" — No. It's still in history, and in forks, clones, CI caches and PR refs. And even purging doesn't un-leak it. **Rotation is mandatory**; purging is hygiene.

### Q51. How do signed commits work? GPG vs SSH vs Sigstore (gitsign).
**Level:** Advanced

**Signing proves the commit was created by the holder of a key. Anyone can set `user.email` to anything, so unsigned authorship is forgeable. Git supports GPG, SSH keys (Git 2.34+) and X.509 / Sigstore keyless signing (gitsign, short-lived certs from OIDC identity).**

```bash
git config --global gpg.format ssh
git config --global user.signingkey ~/.ssh/id_ed25519.pub
git config --global commit.gpgsign true
git commit -S -m "msg"
git log --show-signature
git tag -s v1.0.0 -m "signed release"
```

Upload the signing key to GitHub so commits show **Verified**, and enforce with branch protection "require signed commits".

> **Follow-up trap:** "Squash merging on GitHub — who signs the result?" — GitHub signs the web-merge commit with its own key. Your local signature on the original commits isn't on the squash commit. Policies must account for that.

### Q52. How would you remove a large file or a bad commit deep in history?
**Level:** Advanced

**Use `git filter-repo` for content removal across all history, or interactive rebase for a few recent commits. Either way all downstream hashes change, so a force-push and team coordination are required.**

```bash
git filter-repo --path big.iso --invert-paths
git filter-repo --strip-blobs-bigger-than 50M
git count-objects -vH       # check size before/after
```

> **Follow-up trap:** "Why is `git filter-branch` discouraged?" — It's slow and has many gotchas. Git's own docs recommend `git filter-repo`.

### Q53. You force-pushed over a teammate's commits on a shared branch. How do you recover?
**Level:** Advanced

**The commits still exist in the teammate's local repo (their reflog or `origin/branch` from before they fetched) or in your reflog if you had them. Restore by pushing the correct SHA back. On GitHub, the activity view or events API shows the previous SHA.**

```bash
# teammate:
git reflog show origin/feature     # previous remote-tracking position
git push --force-with-lease origin <old-sha>:feature
```

> **Follow-up trap:** "How do you prevent this?" — Branch protection (no force push on shared branches), `--force-with-lease`, and short-lived personal branches.

### Q54. What is `git rerere`?
**Level:** Advanced

**"Reuse recorded resolution": Git remembers how you resolved a conflict hunk and auto-applies the same resolution when it sees that conflict again. Very useful with repeated rebases of long branches.**

> **Follow-up trap:** "Risk?" — A wrong resolution gets replayed silently. Review with `git diff` and use `git rerere forget path` to clear it.

### Q55. Monorepo vs polyrepo for microservices?
**Level:** Advanced

**A monorepo gives atomic cross-service changes, shared tooling, easy refactoring and single versioning. But it needs path-filtered CI, CODEOWNERS and scaling tools (sparse checkout, partial clone, build caching with Bazel, Nx or Turborepo). Polyrepo gives clear ownership, independent pipelines and permissions, but makes cross-repo changes and dependency drift harder.**

```yaml
# GitHub Actions path filter in a monorepo
on:
  push:
    paths: ["services/payments/**", ".github/workflows/payments.yml"]
```

> **Follow-up trap:** "How do you build only what changed?" — Path filters, `git diff --name-only $BASE...$HEAD`, or the build tool's affected-graph (`nx affected`). Watch for shared libraries: a change there must rebuild its dependents.

### Q56. What is sparse checkout?
**Level:** Advanced

**Sparse checkout populates only a subset of paths in the working tree, which is useful in huge monorepos. Combine it with a partial clone for speed.**

```bash
git clone --filter=blob:none --sparse <url>
git sparse-checkout set services/payments libs/common
```

> **Follow-up trap:** "Does sparse checkout reduce what's downloaded?" — Not by itself. Only combined with `--filter=blob:none`, which fetches blobs on demand.

### Q57. Explain `git cherry-pick` of a merge commit and `-m`.
**Level:** Advanced

**A merge commit has two parents, so "the change it introduced" is ambiguous. `-m 1` means: take the diff relative to parent 1 (the mainline, usually the branch merged **into**). That gives you everything the merged branch brought in.**

> **Follow-up trap:** Same with `git revert -m 1 <merge>`: it undoes the feature while keeping main's line.

### Q58. How does Git detect renames?
**Level:** Advanced

**Git doesn't store renames. At diff/merge time it pairs deleted and added files by content similarity (default 50%, `-M`). Large edits combined with a rename can lose rename detection and cause messy conflicts.**

> **Follow-up trap:** Best practice: commit pure renames (`git mv`) separately from content changes.

### Q59. A repo is huge and clones are slow in CI. What do you do?
**Level:** Advanced

**Use a shallow clone (`--depth 1`) or blobless partial clone, sparse checkout, cached mirrors on runners (`--reference` / `git clone --dissociate`), move binaries to LFS or artifact stores, and purge historical large blobs if justified.**

> **Follow-up trap:** "LFS in CI downloads everything every time." — Cache `.git/lfs`, or fetch only needed paths with `git lfs pull --include`.

### Q60. How do GitOps tools (ArgoCD/Flux) use Git, and what Git practices matter?
**Level:** Advanced

**Git is the single source of truth for desired state. The controller watches a repo, branch or tag and reconciles the cluster to it. Rollback = `git revert` the change. Audit trail = the commit history.**

Practices: separate app source repos from the config/manifests repo (or at least separate paths), have CI update image tags via a PR or commit (or Argo CD Image Updater), protect the config repo, sign commits (Argo CD can verify GPG signatures), and avoid committing plain secrets (use Sealed Secrets, SOPS or External Secrets Operator).

> **Follow-up trap:** "CI and image-updater commits conflict / race on the same file." — Serialize updates (per-env files, a merge queue, retry-on-conflict with rebase), or use Kustomize/Helm values per environment to reduce overlap.

### Q61. How do you enforce commit and branch standards organisation-wide?
**Level:** Advanced

**Server-side: rulesets and branch policies (required checks, signed commits, linear history, naming patterns), push protection for secrets, required workflows. Client-side for fast feedback: pre-commit hooks and commitlint. Plus CI jobs that fail on violations.**

> **Follow-up trap:** "What's the source of truth for enforcement?" — Always server-side or CI. Client-side is convenience only.

### Q62. How do you split one commit into several?
**Level:** Advanced

```bash
git rebase -i <sha>^          # mark the commit as 'edit'
git reset HEAD^               # un-commit, keep changes in working tree
git add -p; git commit -m "part 1"
git add -p; git commit -m "part 2"
git rebase --continue
```

**Stop at the commit with interactive rebase `edit`, mixed-reset it, then recommit in pieces with `add -p`.**

> **Follow-up trap:** "What about the last commit only?" — Simply `git reset HEAD~1` and recommit in parts.

### Q63. What's the difference between `git switch`/`restore` and `git checkout`?
**Level:** Advanced

**`checkout` was overloaded: switching branches **and** restoring files, with a dangerous ambiguity when a branch and file share a name. Git 2.23 split it into `switch` (branches) and `restore` (files).**

> **Follow-up trap:** `git checkout -- .` silently discards all unstaged changes. Know what it does before you run it.

### Q64. What are orphan branches and when are they used?
**Level:** Advanced

**`git switch --orphan gh-pages` creates a branch with no history (no parent), sharing nothing with main. Used for `gh-pages` docs or Helm chart repos served from a branch.**

> **Follow-up trap:** "Can you merge it with main later?" — Only with `--allow-unrelated-histories`.

### Q65. How do you audit "who changed this line and why" when there were refactors?
**Level:** Advanced

```bash
git blame -w -C -C -C file            # ignore whitespace, detect moved/copied code
git blame --ignore-revs-file .git-blame-ignore-revs file   # skip formatting commits
git log -L 120,150:src/app.py         # history of a line range
git log -S "max_retries" -p
```

**Use `blame` with whitespace and move detection, an ignore-revs file for mass-formatting commits, and `log -L` / pickaxe to trace a line's evolution.**

> **Follow-up trap:** GitHub honours `.git-blame-ignore-revs` automatically in its blame view.

### Q66. Scenario: main is broken in production by the last 3 merged PRs; one is a DB migration. How do you roll back?
**Level:** Advanced

**Don't rewrite main. `git revert` the offending merge(s) (`-m 1`) to produce a fix-forward commit that goes through the normal pipeline, or redeploy the previous immutable artifact/tag for a fast rollback. Handle DB migrations separately: they're often not reversible by reverting code.**

- Fastest mitigation: redeploy the previous image (Argo CD rollback / Helm rollback / revert the GitOps commit) or flip the feature flag off.
- Migrations: use expand/contract (backward-compatible schema changes) so old code still works with the new schema. Never auto-run destructive down-migrations.
- Then root cause, add tests, and re-land the fixed changes (revert the revert).

> **Follow-up trap:** "Why not `git reset --hard` and force-push main?" — It breaks everyone's clones, loses audit history, and is usually blocked by branch protection. GitOps controllers would also see a history rewrite.
