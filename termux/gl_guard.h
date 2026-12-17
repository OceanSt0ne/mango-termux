#ifndef TERMUX_GL_GUARD_H
#define TERMUX_GL_GUARD_H

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include <GLES2/gl2.h>

static inline bool termux_ascii_contains_ci(const char *haystack,
		const char *needle) {
	if (haystack == NULL || needle == NULL) {
		return false;
	}
	size_t needle_len = strlen(needle);
	if (needle_len == 0) {
		return true;
	}
	for (const char *p = haystack; *p != '\0'; p++) {
		size_t i = 0;
		while (i < needle_len && p[i] != '\0') {
			unsigned char a = (unsigned char)p[i];
			unsigned char b = (unsigned char)needle[i];
			if (a >= 'A' && a <= 'Z') {
				a = (unsigned char)(a - 'A' + 'a');
			}
			if (b >= 'A' && b <= 'Z') {
				b = (unsigned char)(b - 'A' + 'a');
			}
			if (a != b) {
				break;
			}
			i++;
		}
		if (i == needle_len) {
			return true;
		}
	}
	return false;
}

static inline bool termux_gl_renderer_is_software(void) {
	const char *renderer = (const char *)glGetString(GL_RENDERER);
	if (renderer == NULL) {
		return false;
	}
	return termux_ascii_contains_ci(renderer, "llvmpipe") ||
		termux_ascii_contains_ci(renderer, "softpipe") ||
		termux_ascii_contains_ci(renderer, "swrast") ||
		termux_ascii_contains_ci(renderer, "software");
}

static inline bool termux_ascii_equal_ci(const char *a, const char *b) {
	if (a == NULL || b == NULL) {
		return false;
	}
	while (*a != '\0' && *b != '\0') {
		unsigned char ca = (unsigned char)*a;
		unsigned char cb = (unsigned char)*b;
		if (ca >= 'A' && ca <= 'Z') {
			ca = (unsigned char)(ca - 'A' + 'a');
		}
		if (cb >= 'A' && cb <= 'Z') {
			cb = (unsigned char)(cb - 'A' + 'a');
		}
		if (ca != cb) {
			return false;
		}
		a++;
		b++;
	}
	return *a == '\0' && *b == '\0';
}

static inline bool termux_allow_software_renderer(void) {
	const char *value = getenv("MANGO_TERMUX_ALLOW_SOFTWARE");
	if (value == NULL || value[0] == '\0') {
		return false;
	}
	return !(strcmp(value, "0") == 0 ||
		termux_ascii_equal_ci(value, "false") ||
		termux_ascii_equal_ci(value, "no") ||
		termux_ascii_equal_ci(value, "off"));
}

#endif /* TERMUX_GL_GUARD_H */
