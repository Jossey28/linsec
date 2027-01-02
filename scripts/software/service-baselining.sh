#!/usr/bin/env bash





#
# SystemD Baselining
#
case "${init}" in
'systemd')
	while IFS='' read -r -d '' path; do
		# Symlinks
		if [[ -h ${path} ]]; then
			resolved_path="$(readlink -- "${path}")"
			case "${resolved_path}" in
			/lib/systemd/system/*|/usr/lib/systemd/system/*)
				vendor_svcs+=("${path}")
				log i "Vendor service: ${path@Q}"
				;;
			/dev/null)
				masked_svcs+=("${path}")
				log i "Masked service: ${path@Q}"
				;;
			*)
				custom_symlinked_svcs+=("${path}")
				log w "Custom (and symlinked) service: ${path@Q}"
				;;
			esac
		#
		# Directories
		elif [[ -d ${path} ]]; then
			case "${path}" in
			*.d)
				overrides_dirs+=("${path}")
				log w "Service configuration overrides directory: ${path@Q}"
				;;
			*.wants)
				depends_dirs+=("${path}")
				log i "Service dependencies directory: ${path@Q}"
				;;
			*)
				unknown_dirs+=("${path}")
				log w "Unidentified directory: ${path@Q}"
				;;
			esac
		#
		# Normal files
		elif [[ -f ${path} ]]; then
			custom_svcs+=("${path}")
			log w "Custom service: ${path@Q}"
		fi
	done < <(find /etc/systemd/system -maxdepth 1 -mindepth 1 -print0)
	# With no arguments, printf would write a NUL for a nonexistent path.
	write_paths() {
		local file="$1"
		shift
		if (($#)); then
			printf '%s\0' "$@" >"${log_dir}/${file}"
		else
			: >"${log_dir}/${file}"
		fi
	}
	write_paths masked-services.txt "${masked_svcs[@]}"
	write_paths 'custom-services-(symlinked).txt' "${custom_symlinked_svcs[@]}"
	write_paths service-overrides-dirs.txt "${overrides_dirs[@]}"
	write_paths service-dependencies-dirs.txt "${depends_dirs[@]}"
	write_paths service-unknown-dirs.txt "${unknown_dirs[@]}"
	write_paths custom-services.txt "${custom_svcs[@]}"
	;;
'init')
	case "${pkg_backend}" in
	'pkg')
		mapfile -t output < <(pkg which /etc/rc.d/*)
		for line in "${output[@]}"; do
			if [[ ${line} == *'not found'* ]]; then
				log w "${line}"
			else
				log i "${line}"
			fi
		done
		;;
	'dnf'|'yum')
		for path in /etc/rc.d/init.d/*; do
			rpm -q -f "${path}" 2> >(log w) | log i
		done
		;;
	esac
	;;
esac
