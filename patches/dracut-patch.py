#!/usr/bin/env python3

def patch(path, replacements):
    with open(path) as f:
        src = f.read()
    for old, new in replacements:
        assert old in src, f"Pattern not found in {path}:\n{old!r}"
        src = src.replace(old, new, 1)
    with open(path, "w") as f:
        f.write(src)
    print(f"patched {path}")

patch(
	"/usr/lib/dracut/modules.d/45url-lib/url-lib.sh",
	[
		(
			'    nfs_to_var "$url" || return 255',
			"    nfs_to_var \"$url\" || return 255\n"
			"    if [ -z \"$options\" ] && [ \"${path#*:}\" != \"$path\" ]; then\n"
			"        options=\"${path#*:}\"\n"
			"        path=\"${path%%:*}\"\n"
			"    fi\n",
		),
	],
)
