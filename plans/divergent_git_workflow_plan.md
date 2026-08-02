# Divergent Git Workflow Plan: Proprietary Backup vs. Student Origin

This document outlines the workflow and commands to reset `origin/distributed-backtester` to commit `48449a2` and establishes a divergent development model that separates your private, proprietary code (`backup`) from the shared repository (`origin` owned by students) while allowing you to pull their updates.

---

## 1. Resetting the Remote `origin` Branch

If your GitHub user account has standard write access to `origin` (and the branch is not marked as "Protected" in GitHub repository settings), you can force-rewrite history on the remote.

### Steps to Reset `origin/distributed-backtester` to `48449a2`:
Run a force-push that targets the remote branch directly with the historical commit hash:
```bash
git push --force origin 48449a2:distributed-backtester
```

*   **If it succeeds**: The remote branch is successfully rolled back.
*   **If it fails with `[rejected - non-fast-forward]` or `[remote rejected] (protected branch)`**: The students have enabled branch protection rules on `origin` that block force-pushes. In this case, you cannot rewrite history on `origin` and must use the divergent workflow below.

---

## 2. The Divergent Workflow Model (Sandboxed Private Dev)

To keep your proprietary trading strategies and OCaml execution code private on `backup` while continuing to sync improvements made by your students on `origin`, you should decouple your local branch mappings.

```
       [origin/distributed-backtester] (Students - Public/Shared)
                      │
                      ▼ (git pull / merge student updates)
               [local/private-dev]
                      │
                      ▼ (git push - Only goes to backup)
       [backup/distributed-backtester] (Private Fork - Proprietary)
```

### Step 1: Create a Dedicated Private Development Branch
Create a branch that points to your current local state but is configured to track your private `backup` remote, not `origin`:
```bash
# Rename or create your local tracking branch
git checkout -b private-dev

# Set the push target exclusively to your private backup remote
git branch --set-upstream-to=backup/distributed-backtester private-dev
```

### Step 2: Syncing Student Updates (One-Way Merge)
When students make changes to the base simulator or proof files on `origin` that you want to integrate:
```bash
# Fetch latest commits from both remotes
git fetch --all

# Merge student updates from origin into your private branch
git merge origin/distributed-backtester
```
*Resolve any conflicts locally. This brings their updates into your private workspace without exposing your local code.*

### Step 3: Pushing Your Private Work
When you commit new strategies, MM utilities, or private benchmarks, push them **only** to your backup:
```bash
git push backup private-dev:distributed-backtester
```

---

## 3. Selective Sharing (Cherry-Picking)

If you fix an engine bug or compile error that you want to share with the students on `origin` without exposing your proprietary strategies, you can cherry-pick specific commits.

```bash
# 1. Checkout a temporary clean branch tracking origin
git checkout -b temp-share origin/distributed-backtester

# 2. Cherry-pick the specific non-proprietary commit hash from your private history
git cherry-pick <commit-hash>

# 3. Push only this commit to origin
git push origin temp-share:distributed-backtester

# 4. Clean up the temporary branch
git checkout private-dev
git branch -D temp-share
```
This isolates the fix and pushes it to the students' repository while keeping your proprietary strategies sandboxed on `backup`.
