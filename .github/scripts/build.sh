#!/bin/bash
set -euxo pipefail

clone=false
use_gentoo_source_tar=false
if [[ "${1:-}" == "-c" ]]; then
    clone=true && shift
elif [[ "${1:-}" == "-g" ]]; then
    use_gentoo_source_tar=true && shift
fi
crubit_rev="${1:-""}"

. "/repo/scripts/shared.sh"

setup_paths

if [ "$_prepare_only" = true ]; then
    fetch_sources "$clone" "$use_gentoo_source_tar" "$crubit_rev"
    apply_patches
    apply_domsub
	install_rustup
    write_gn_args
    fix_tool_downloading
    setup_toolchain
    gn_gen
else
    _task_timeout=18000
    export RUSTC_BOOTSTRAP=1
    export RUSTFLAGS+=' -Clink-args=-Wl,-z,origin -Clink-args=-Wl,-rpath,$ORIGIN/../lib'
    
	cd "$_src_dir"

    set +e
	# Run Ninja build with maximum verbosity, explain logs, and preserved .rsp files
	NINJA_STATUS="[%f/%t | %e s | %p] " timeout -k 5m -s INT "${_task_timeout}"s ninja -v -d explain -d keeprsp -C out/Default chrome chromedriver 2>&1 | tee -a out/Default/ninja_build.log
    rc=$?
    set -e

	if [ "$rc" -eq 0 ]; then
		# Dump the static command list
        ninja -C out/Default -t commands chrome chromedriver > out/Default/build_commands.txt
        ninja -C out/Default -t deps > out/Default/deps.txt

		# Export the complete transitive input graph for chrome and chromedriver
		{
		echo "=== INPUTS FOR: chrome ==="
		ninja -C out/Default -t inputs chrome
		echo ""
		echo "=== INPUTS FOR: chromedriver ==="
		ninja -C out/Default -t inputs chromedriver
		} > out/Default/ninja_inputs.txt
		

		# Archive everything together (including toolchain.ninja files)
        tar -czvf "${_out_dir}/chromium_build_log.tar.gz" \
            -C out/Default \
            ninja_build.log \
            build_commands.txt \
            deps.txt \
			ninja_inputs.txt \
            args.gn \
            build.ninja \
            .ninja_log \
            .ninja_deps \
            $(cd out/Default && find . -name "*.rsp" -o -name "toolchain.ninja")
    fi

    if [ "${_gha_final}" != "true" ] && [ "$rc" -eq 124 ]; then
        echo "Task timed out after ${_task_timeout}s; continuing in next run."
        echo "status=running" >> "$GITHUB_OUTPUT"
        exit 0
    elif [ "$rc" -eq 0 ] && [ -x "${_out_dir}/chrome" ] && [ -x "${_out_dir}/chromedriver" ]; then
        echo "status=completed" >> "$GITHUB_OUTPUT"
    fi

    exit "$rc"
fi
