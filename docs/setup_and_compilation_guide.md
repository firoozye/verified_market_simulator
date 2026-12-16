# Environment Setup, Compilation, and Backup Guide

This document describes how to execute simulator tasks, configure development environments on new machines, set up backup repository remotes, and manage OCaml/Coq/Rocq build dependencies.

---

## 1. Running Dune Commands (opam exec)

If running `dune` directly results in a command-not-found error (e.g. `dune: command not found`), it is because `dune` is installed inside an isolated OCaml compiler switch rather than your global system `$PATH`. 

To run Dune commands, prefix them with `opam exec --`. This tells the OCaml package manager to execute the binary within the context of the active compiler switch:

* **Build the project**:
  ```bash
  opam exec -- dune build
  ```
* **Run unit tests**:
  ```bash
  opam exec -- dune test
  ```
* **Execute the coordinator**:
  ```bash
  opam exec -- dune exec coordinator -- -input data/aapl_output.bin -strides 5 -workers 4
  ```

Alternatively, you can load the opam environment variables directly into your current shell session so that `dune` can be run without the prefix:
```bash
eval $(opam env)
dune build
dune test
```

---

## 2. Setting Up the Project on a New Machine

To compile the matching engine and run the simulator on another computer, follow these installation steps:

### Step 2.1: Install OPAM
Install the OCaml Package Manager (`opam`) using your system's package manager:
* **Ubuntu / Debian**:
  ```bash
  sudo apt-get install opam build-essential -y
  ```
* **macOS (Homebrew)**:
  ```bash
  brew install opam
  ```

### Step 2.2: Initialize OPAM and Compiler Switch
Initialize opam and create an OCaml 5 compiler switch. OCaml `5.2.0` is required for multicore parallel execution (`Domain`) and lock-free atomic registers (`Atomic`):
```bash
# Initialize opam
opam init --bare -y

# Create and select the OCaml 5.2.0 switch
opam switch create TVMS_switch 5.2.0
eval $(opam env)
```

### Step 2.3: Install Dependencies
Install the Dune build system, Coq proof assistant, and required packages:
```bash
opam update
opam install dune yojson coq cmdliner -y
```

Once installed, compile and verify the project:
```bash
# Build the verified Rocq engine and simulator binaries
dune build

# Run the complete test suite (unit tests, invariant checks, parity harnesses)
dune exec simulator/tests/test_suite.exe
```

To run the main simulator on a packed binary dataset:
```bash
dune exec simulator/bin/main.exe -- -input data/output_dense.bin
```

### Step 2.4: Compiling Sample Datasets
To prevent repository bloat and avoid accidental leakage of proprietary datasets if the repository is made public, no binary data feeds (`.bin`) or raw LOBSTER CSV files are checked into Git.

To compile raw LOBSTER CSV files into the TVMS binary format, use the Python preprocessor:
```bash
PYTHONPATH=. python3 -m src.preprocessor.main \
  data/AMZN_2012-06-21_34200000_57600000_message_10.csv \
  data/AMZN_2012-06-21_34200000_57600000_orderbook_10.csv \
  data/amzn_sample.bin
```
Alternatively, the OCaml preprocessor binary can be executed via:
```bash
dune exec simulator/bin/preprocess.exe -- -msg data/message.csv -book data/orderbook.csv -out data/sample.bin
```
This generates the compact binary feed which you can pass to the simulator or coordinator.

---

## 3. Configuring Multiple Git Remotes for Backup

To protect against losing access to the main GitHub repository, you can configure git to push to multiple remote hosts.

### Step 3.1: Add a Backup Remote
If you have a backup Git repository (e.g. GitLab, a personal server, or another GitHub account), register it under a custom name (e.g. `backup`):
```bash
git remote add backup git@github.com:yourusername/backup-repo-name.git
```
To push your branches and tags to this backup host manually, run:
```bash
git push backup distributed-backtester
```

### Step 3.2: Automated Push to Both Remotes
You can configure Git so that running a single `git push origin` command automatically pushes your commits to **both** the primary and backup repositories simultaneously. 

Run the following commands to add secondary push URLs to your `origin` remote:
```bash
# Step 1: Ensure the primary push URL is explicitly set
git remote set-url --add --push origin git@github.com:alunity/The-Verified-Market-Simulator.git

# Step 2: Add the backup push URL
git remote set-url --add --push origin git@github.com:yourusername/backup-repo-name.git
```

Verify your remotes using:
```bash
git remote -v
```
You will see that `origin` now has multiple push destinations. When you run `git push origin distributed-backtester`, Git will push your code to both repositories.

---

## 4. Coq to Rocq Upgrade Path

The Coq proof assistant project is rebranding to Rocq, and Dune version 3.24 will completely deprecate the `coq.theory` build language. 

### Current State
We have suppressed the deprecation warnings in `simulator/dune-project` by adding:
```dune
(warnings (deprecated_coq_lang disabled))
```

### Upgrading when Needed
When you decide to upgrade your toolchain to Dune 3.24+ and Rocq:
1. Ensure your new machine has the new Rocq compiler installed (part of the Coq Platform/Rocq Platform).
2. Open `simulator/proofs/dune` (and other proofs dune configurations) and update the Coq declarations:
   * Change `(coq.theory ...)` declarations to `(rocq.theory ...)`.
   * Change `.v` proof extensions to the new `.v` or `.rocq` formats if mandated by the compiler.
3. Update `simulator/dune-project` to specify `(using rocq 1.0)` instead of `(using coq 0.3)`.

---

## 5. Configuring Git LFS for Large Binary Datasets

If you decide to track large datasets (such as `.bin` or `.7z` files) directly in your Git history rather than ignoring them, you should use Git LFS (Large File Storage) to prevent history bloat on your remote repository.

### Step 5.1: Install Git LFS
Install Git LFS on your machine:
* **Ubuntu / Debian**:
  ```bash
  sudo apt-get install git-lfs -y
  ```
* **macOS (Homebrew)**:
  ```bash
  brew install git-lfs
  ```

### Step 5.2: Initialize LFS in the Repository
Initialize Git LFS inside the project directory:
```bash
git lfs install
```

### Step 5.3: Track Specific Large Files
Configure Git LFS to track only the specific public sample binary dataset (preventing tracking of other proprietary binary files in the `data/` directory):
```bash
git lfs track "data/amzn_sample.bin"
```
This updates the `.gitattributes` file. You must add and commit `.gitattributes` to the repository:
```bash
git add .gitattributes
git commit -m "Configure Git LFS to track amzn_sample.bin"
```

### Step 5.4: Adding and Pushing Large Files
You can now commit and push large binary files using standard Git commands. Git LFS will intercept them and upload the raw file contents to the LFS media server, keeping your Git commits tiny:
```bash
# Add file normally (LFS handles the binary storage)
git add data/amzn_sample.bin
git commit -m "Add public AMZN binary via Git LFS"

# Push to your remote repository
git push origin distributed-backtester
```

