# ---------------------------------------------------------------------------
# Mutation isolation. Sourced by scripts/mutation-tests.sh.
#
# Round 12 left a planted bypass in Sources/ApexExperience/NetworkVerifier.swift
# as an uncommitted edit, and compiled it into .build/debug/apex. The run had
# been backgrounded and was killed; the restore was a shell trap, and a trap
# does not run on SIGKILL; the only pristine copy was in a mktemp directory
# that was then cleared.
#
# Three properties replace that, and none of them is a trap:
#
#   1. Mutations are written to a disposable copy of the tree, never to the
#      repository. The repository is mounted into no container during a
#      mutation run. A kill at any instant therefore leaves the canonical
#      sources byte-identical, because nothing ever wrote to them.
#   2. The restore reference is the repository itself, read-only. There is no
#      backup to lose: restoring a file is copying it back out of the tree it
#      came from.
#   3. Build artifacts land in the copy's own .build. The canonical
#      .build/debug/apex is digested before and after and must not move.
#
# The trap that remains frees disk. If it never runs, the next run detects the
# abandoned state and discards the copy rather than trusting it.
# ---------------------------------------------------------------------------

MUTATION_ROOT="${APEX_MUTATION_ROOT:-$ROOT/.build/mutation}"
TREE="$MUTATION_ROOT/tree"
RESULTS="$MUTATION_ROOT/results"
LOGS="$MUTATION_ROOT/logs"
LOCK="$MUTATION_ROOT/lock"
STATE="$MUTATION_ROOT/state"
CANDIDATE_FILE="$MUTATION_ROOT/candidate"

# Everything a mutation could reach. Hashing the whole repository would make
# the pre-control integrity check cost more than the build it guards.
CANONICAL_SCOPE=(Sources Tests Package.swift)

die() { printf 'mutation harness: %s\n' "$*" >&2; exit 2; }

# What the candidate IS, for the record: the commit and the digest of
# everything a mutation can reach.
candidate_identity() {
    printf '%s %s\n' "$(candidate_revision)" "$(canonical_digest)"
}

candidate_revision() {
    git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo "no-git"
}

# What binds the evidence, and the only thing a mid-sweep check compares: the
# sources the compiler reads. A sweep takes hours, and a doc-only commit in
# that window moves HEAD without changing a single byte the mutants are built
# from. Aborting on that would be a false alarm; ignoring a change under
# Sources, Tests or Package.swift would be a lie. The report states both, and
# `git diff <revision>..HEAD -- Sources Tests Package.swift` proves the claim.
candidate_binding() {
    canonical_digest
}

canonical_digest() {
    (
        cd "$ROOT" || exit 1
        find "${CANONICAL_SCOPE[@]}" -type f -print0 2>/dev/null \
            | LC_ALL=C sort -z \
            | xargs -0 sha256sum 2>/dev/null \
            | sha256sum \
            | cut -d' ' -f1
    )
}

binary_digest() {
    if [ -f "$ROOT/.build/debug/apex" ]; then
        sha256sum "$ROOT/.build/debug/apex" | cut -d' ' -f1
    else
        printf 'absent\n'
    fi
}

# --- the lock, and what a stale one means -----------------------------------

acquire_lock() {
    mkdir -p "$MUTATION_ROOT"
    if mkdir "$LOCK" 2>/dev/null; then
        printf '%s\n' "$$" > "$LOCK/pid"
        return 0
    fi
    local holder
    holder="$(cat "$LOCK/pid" 2>/dev/null || echo "")"
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        die "another mutation run (pid $holder) holds $LOCK. Concurrent runs would mutate one tree from two directions; refusing."
    fi
    printf 'reclaiming the lock from pid %s, which is gone.\n' "${holder:-unknown}"
    # A run that died holding the lock may have died between planting a
    # mutation and restoring it. The copy is not trusted after that.
    TREE_CONTAMINATED=1
    printf '%s\n' "$$" > "$LOCK/pid"
}

release_lock() { rm -rf "$LOCK"; }

mark_state() { printf '%s\n' "$1" > "$STATE"; }

# --- the disposable copy ----------------------------------------------------

# A plain copy, not a git worktree: a worktree's .git file points at an
# absolute host path that does not resolve inside the container, and the copy
# has to carry uncommitted work anyway.
materialise_tree() {
    local reason="$1"
    printf 'materialising the mutation tree (%s)\n' "$reason"
    rm -rf "$TREE"
    mkdir -p "$TREE"
    # --exclude .build twice over: the canonical artifacts must not be copied
    # in (they would be rebuilt anyway) and MUTATION_ROOT itself lives there,
    # so copying it would recurse.
    tar -C "$ROOT" \
        --exclude=./.git \
        --exclude=./.build \
        -cf - . 2>/dev/null | tar -C "$TREE" -xf -
    [ -x "$TREE/scripts/swift-docker.sh" ] \
        || die "the copy has no runner at scripts/swift-docker.sh"
    [ -f "$TREE/Package.swift" ] \
        || die "the copy has no Package.swift"
    printf '%s\n' "$CANDIDATE" > "$CANDIDATE_FILE"
}

# Restoring is copying back out of the repository, which is the one thing here
# that is never written to.
restore() {
    local relative
    for relative in "${MUTATED[@]:-}"; do
        [ -n "$relative" ] || continue
        cp "$ROOT/$relative" "$TREE/$relative"
    done
    MUTATED=()
}
