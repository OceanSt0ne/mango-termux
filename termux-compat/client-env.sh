# shellcheck shell=bash
#
# client-env.sh - shared native client HWA environment for mango-termux.
#
# Native Termux (Bionic) clients on Adreno/KGSL use stock Mesa Zink on the
# Bionic Freedreno Turnip Vulkan ICD.  Noctalia's glibc rootfs owns its own
# Mesa/Vulkan/EGL paths in runtime.env; those paths must never leak into native
# clients.  This file is a side-effect-free shell library: sourcing it only
# defines functions.

mango_hwa_kgsl_present() {
	[[ -e /dev/kgsl-3d0 ]]
}

mango_hwa_bionic_icd() {
	local prefix=${PREFIX:-/data/data/com.termux/files/usr}
	local candidate lib dir base libbase

	for candidate in \
		"$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json" \
		"$prefix/opt/mesa-kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json"; do
		# Never accept rootfs/glibc or Noctalia's private runtime manifests.
		case "$candidate" in
			*/libexec/mango-termux/*|*/rootfs/*|libexec/mango-termux/*|rootfs/*)
				continue
				;;
		esac
		[[ -r $candidate && -f $candidate ]] || continue
		base=${candidate##*/}
		case "${base,,}" in
			*lvp*|*swiftshader*) continue ;;
		esac

		lib="$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
			"$candidate" 2>/dev/null | head -n 1)"
		[[ -n $lib ]] || continue
		if [[ $lib != /* ]]; then
			dir=${candidate%/*}
			lib="$dir/$lib"
		fi
		libbase=${lib##*/}
		case "${libbase,,}" in
			*lvp*|*swiftshader*) continue ;;
		esac
		case "$lib" in
			*/libexec/mango-termux/*|*/rootfs/*|libexec/mango-termux/*|rootfs/*)
				continue
				;;
		esac
		[[ -e $lib ]] || continue

		printf '%s\n' "$candidate"
		return 0
	done

	return 1
}

mango_hwa_drivers_path() {
	local prefix=${PREFIX:-/data/data/com.termux/files/usr}
	local candidate

	for candidate in \
		"$prefix/lib/dri" \
		"$prefix/opt/mesa-kgsl/lib/dri"; do
		case "$candidate" in
			*/libexec/mango-termux/*|*/rootfs/*|libexec/mango-termux/*|rootfs/*)
				continue
				;;
		esac
		if [[ -e $candidate/zink_dri.so ]]; then
			printf '%s\n' "$candidate"
			return 0
		fi
	done

	return 1
}

mango_hwa_xwayland_dri3_active() {
	local prefix=${PREFIX:-/data/data/com.termux/files/usr}
	local glamor=${MANGO_XWAYLAND_GLAMOR:-}

	if [[ -n $glamor ]]; then
		[[ $glamor == 1 ]]
		return
	fi
	[[ -e /dev/kgsl-3d0 && -x "$prefix/opt/xwayland-kgsl/bin/Xwayland" ]]
}

mango_hwa_reset_stale_env() {
	unset LIBGL_ALWAYS_SOFTWARE LIBGL_ALWAYS_INDIRECT \
		LIBGL_DRI3_DISABLE \
		MESA_GLX_FORCE_INDIRECT MESA_LOADER_DRIVER_OVERRIDE \
		GALLIUM_DRIVER TU_DEBUG ZINK_DESCRIPTORS \
		MESA_VK_WSI_DEBUG MESA_VK_WSI_PRESENT_MODE \
		MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE \
		LIBGL_DRIVERS_PATH GBM_BACKENDS_PATH \
		VK_ICD_FILENAMES VK_DRIVER_FILES VK_ADD_DRIVER_FILES \
		EGL_PLATFORM __EGL_VENDOR_LIBRARY_DIRS \
		__EGL_VENDOR_LIBRARY_FILENAMES FD_KGSL_DMABUF
	unset NOCTALIA_ROOTFS NOCTALIA_LOADER NOCTALIA_RPATH \
		NOCTALIA_NATIVE_BIN NOCTALIA_ASSETS_DIR \
		NOCTALIA_TERMUX_GLIBC_LIBS NOCTALIA_EGL_LIB \
		NOCTALIA_EGL_MANIFEST NOCTALIA_DIRECT_LOADER \
		NOCTALIA_EGL_DIR NOCTALIA_EGL_VENDOR_FILENAMES \
		NOCTALIA_LIBGL_DRIVERS NOCTALIA_GBM_BACKENDS \
		NOCTALIA_GPU_MODEL NOCTALIA_LOW_END_GPU NOCTALIA_KGSL \
		NOCTALIA_DRIVER_KGSL NOCTALIA_HWA NOCTALIA_SOFTWARE_FALLBACK \
		NOCTALIA_VULKAN_DIR NOCTALIA_VULKAN_FREEDRENO \
		NOCTALIA_VULKAN_LVP NOCTALIA_HAS_QT \
		NOCTALIA_QML_CACHE NOCTALIA_QML_IMPORT NOCTALIA_QT_PLUGIN \
		NOCTALIA_QT_PLATFORM_PLUGIN NOCTALIA_QT_LOGGING \
		NOCTALIA_DBUS_WRAPPED NOCTALIA_TU_DEBUG
}

mango_hwa_apply_native_env() {
	mango_hwa_kgsl_present || return 0

	local prefix=${PREFIX:-/data/data/com.termux/files/usr}
	local drivers icd rt compat entry ldpath
	local -a parts=() kept=()
	local seen_compat=0

	export GALLIUM_DRIVER=zink
	export TU_DEBUG="${MANGO_CLIENT_TU_DEBUG:-noconform}"
	if mango_hwa_xwayland_dri3_active; then
		# KGSL glamor Xwayland DRI3 lets Mesa auto-select Zink/Turnip.
		# Do not pin the loader override: launchers that pin their own
		# Vulkan driver (for example Steam's SwiftShader) inherit it and
		# break with a Zink-over-SwiftShader mismatch.
		unset MESA_LOADER_DRIVER_OVERRIDE
		export LIBGL_DRI3_DISABLE=0
	else
		export MESA_LOADER_DRIVER_OVERRIDE=zink
		export LIBGL_DRI3_DISABLE=1
	fi
	export MESA_GL_VERSION_OVERRIDE=4.5
	export MESA_GLSL_VERSION_OVERRIDE=450
	export LIBGL_ALWAYS_SOFTWARE=0
	export LIBGL_ALWAYS_INDIRECT=0
	export MESA_GLX_FORCE_INDIRECT=0
	export MESA_VK_WSI_PRESENT_MODE="${MESA_VK_WSI_PRESENT_MODE:-fifo}"
	export MESA_VK_WSI_DEBUG="${MESA_VK_WSI_DEBUG:-sw}"

	if drivers="$(mango_hwa_drivers_path)"; then
		export LIBGL_DRIVERS_PATH="$drivers"
	else
		unset LIBGL_DRIVERS_PATH
	fi

	if icd="$(mango_hwa_bionic_icd)"; then
		export VK_DRIVER_FILES="$icd"
		export VK_ICD_FILENAMES="$icd"
	else
		unset VK_DRIVER_FILES VK_ICD_FILENAMES
	fi

	rt=${XDG_RUNTIME_DIR:-${TMPDIR:-$prefix/tmp}}
	compat="$rt/mango-wlcompat"
	ldpath=""

	if [[ -n ${LD_LIBRARY_PATH:-} ]]; then
		IFS=: read -r -a parts <<< "${LD_LIBRARY_PATH:-}"
		for entry in "${parts[@]}"; do
			[[ -z $entry ]] && continue
			if [[ $entry == "$compat" ]]; then
				seen_compat=1
				continue
			fi
			case "$entry" in
				*/libexec/mango-termux/*|*/rootfs/*|libexec/mango-termux/*|rootfs/*|\
					*/opt/mesa-kgsl|*/opt/mesa-kgsl/*)
					continue
					;;
			esac
			kept+=("$entry")
		done
	fi

	if [[ -d $compat || $seen_compat -eq 1 ]]; then
		ldpath="$compat"
	fi
	for entry in "${kept[@]}"; do
		ldpath="${ldpath:+$ldpath:}$entry"
	done

	if [[ -n $ldpath ]]; then
		export LD_LIBRARY_PATH="$ldpath"
	else
		unset LD_LIBRARY_PATH
	fi
}

mango_hwa_emit_session_exports() {
	local prefix=${PREFIX:-/data/data/com.termux/files/usr}
	local rt compat drivers icd entry ldpath
	local tu_debug="${MANGO_CLIENT_TU_DEBUG:-noconform}"
	local present_mode="${MESA_VK_WSI_PRESENT_MODE:-fifo}"
	local wsi_debug="${MESA_VK_WSI_DEBUG:-sw}"
	local dri3_disable=1
	local -a parts=()

	if mango_hwa_xwayland_dri3_active; then
		dri3_disable=0
	fi

	rt=${XDG_RUNTIME_DIR:-${TMPDIR:-$prefix/tmp}}
	compat="$rt/mango-wlcompat"

	drivers="$(mango_hwa_drivers_path 2>/dev/null)" || drivers=""
	icd="$(mango_hwa_bionic_icd 2>/dev/null)" || icd=""

	ldpath="$compat"
	if [[ -n ${LD_LIBRARY_PATH:-} ]]; then
		IFS=: read -r -a parts <<< "${LD_LIBRARY_PATH:-}"
		for entry in "${parts[@]}"; do
			[[ -z $entry ]] && continue
			[[ $entry == "$compat" ]] && continue
			case "$entry" in
				*/libexec/mango-termux/*|*/rootfs/*|libexec/mango-termux/*|rootfs/*|\
					*/opt/mesa-kgsl|*/opt/mesa-kgsl/*)
					continue
					;;
			esac
			ldpath="$ldpath:$entry"
		done
	fi

	if mango_hwa_kgsl_present; then
		printf 'export GALLIUM_DRIVER=%q\n' zink
		if mango_hwa_xwayland_dri3_active; then
			printf 'unset MESA_LOADER_DRIVER_OVERRIDE\n'
		else
			printf 'export MESA_LOADER_DRIVER_OVERRIDE=%q\n' zink
		fi
		printf 'export TU_DEBUG=%q\n' "$tu_debug"
		printf 'export LIBGL_DRI3_DISABLE=%q\n' "$dri3_disable"
		printf 'export MESA_GL_VERSION_OVERRIDE=%q\n' 4.5
		printf 'export MESA_GLSL_VERSION_OVERRIDE=%q\n' 450
		printf 'export LIBGL_ALWAYS_SOFTWARE=%q\n' 0
		printf 'export LIBGL_ALWAYS_INDIRECT=%q\n' 0
		printf 'export MESA_GLX_FORCE_INDIRECT=%q\n' 0
		printf 'export MESA_VK_WSI_PRESENT_MODE=%q\n' "$present_mode"
		printf 'export MESA_VK_WSI_DEBUG=%q\n' "$wsi_debug"
		if [[ -n $drivers ]]; then
			printf 'export LIBGL_DRIVERS_PATH=%q\n' "$drivers"
		else
			printf 'unset LIBGL_DRIVERS_PATH\n'
		fi
		printf 'export LD_LIBRARY_PATH=%q\n' "$ldpath"
		if [[ -n $icd ]]; then
			printf 'export VK_DRIVER_FILES=%q\n' "$icd"
			printf 'export VK_ICD_FILENAMES=%q\n' "$icd"
		else
			printf 'unset VK_DRIVER_FILES VK_ICD_FILENAMES\n'
		fi
		printf 'unset EGL_PLATFORM\n'
	else
		# Previous safe non-KGSL block: stock Mesa Zink with GL overrides and
		# whichever native Bionic Freedreno ICD/driver tree is installed.
		printf 'export MESA_LOADER_DRIVER_OVERRIDE=%q\n' zink
		printf 'export GALLIUM_DRIVER=%q\n' zink
		printf 'export LIBGL_ALWAYS_SOFTWARE=%q\n' 0
		printf 'export MESA_GL_VERSION_OVERRIDE=%q\n' 4.5
		printf 'export MESA_GLSL_VERSION_OVERRIDE=%q\n' 450
		if [[ -n $drivers ]]; then
			printf 'export LIBGL_DRIVERS_PATH=%q\n' "$drivers"
		else
			printf 'unset LIBGL_DRIVERS_PATH\n'
		fi
		printf 'export LD_LIBRARY_PATH=%q\n' "$ldpath"
		printf 'export MESA_VK_WSI_DEBUG=%q\n' "$wsi_debug"
		if [[ -n $icd ]]; then
			printf 'export VK_DRIVER_FILES=%q\n' "$icd"
			printf 'export VK_ICD_FILENAMES=%q\n' "$icd"
		else
			printf 'unset VK_DRIVER_FILES VK_ICD_FILENAMES\n'
		fi
		printf 'unset EGL_PLATFORM\n'
	fi
}
