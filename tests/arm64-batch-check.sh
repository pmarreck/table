# Run in a subshell so a negative control has no effects on the real suite.
# Four fake implementations exercise two batches. The first failure must be
# returned even when the last child succeeds.
(
    root=$(mktemp -d "$TMPDIR/table-batch-control.XXXXXXXX") || exit 1
    check_job() {
        [[ $TMPDIR != "$root" && $HOME == "$TMPDIR" ]] || return 10
        mkdir "$TMPDIR/only-once" || return 11
        printf '%s\n' "$TMPDIR" > "$root/$1" || return 12
        if [[ $1 == first ]]; then return 23; fi
    }
    status=0
    TMPDIR=$root run_batch 2 check_job first second third fourth || status=$?
    [[ $status == 23 ]] || { echo "lost failing job status: $status" >&2; exit 1; }
    for name in first second third fourth; do
        [[ -s $root/$name ]] || exit 1
    done
    [[ $(sort -u "$root"/{first,second,third,fourth} | wc -l) == 4 ]] || exit 1
    TMPDIR=$root run_batch 1 check_job a b || exit 1
    [[ -s $root/a && -s $root/b ]] || exit 1
)
