# Run the per-implementation checks in bounded groups. Keep all output for
# diagnostics, in argument order, and reap every child even on an early error.
# @big_o {"function":"arm64::run_batch","id":"arm64_jobs","n":"implementations","m":"log bytes","work":"job launches plus bytes replayed","model":"O(n+m)"}
run_batch() {
    local limit=$1 task=$2 batch_dir status=0 item i code
    local -a jobs=()
    shift 2
    [[ $limit =~ ^[1-9][0-9]*$ && $# -gt 0 ]] || return 2
    batch_dir=$(mktemp -d "$TMPDIR/table-arm64.XXXXXXXX") || return 1
    while (( $# )); do
        jobs=()
        while (( $# && ${#jobs[@]} < limit )); do
            i=${#jobs[@]}
            item=$1
            shift
            (
                TMPDIR=$(mktemp -d "$batch_dir/job.XXXXXXXX") || exit 1
                export TMPDIR HOME="$TMPDIR" TMP="$TMPDIR" TEMP="$TMPDIR"
                "$task" "$item"
            ) > "$batch_dir/$i.log" 2>&1 &
            jobs+=("$!")
        done
        for i in "${!jobs[@]}"; do
            wait "${jobs[i]}" || { code=$?; if (( status == 0 )); then status=$code; fi; }
            cat "$batch_dir/$i.log" || status=1
        done
    done
    return "$status"
}

# Verify the IDs recorded after all four CLIs agreed, independently of the
# comparison runner's partition logic. An absent report also fails awk.
# @big_o {"function":"arm64::verify_parity","id":"arm64_coverage","n":"case IDs","work":"IDs checked","model":"O(n)"}
verify_parity() {
    local total=$1
    shift
    [[ $total =~ ^[1-9][0-9]*$ && $# -gt 0 ]] || return 2
    awk -v total="$total" '
        !/^[1-9][0-9]*$/ || $1 > total || seen[$1]++ { invalid = 1 }
        END { if (invalid || NR != total) exit 1 }
    ' "$@"
}
