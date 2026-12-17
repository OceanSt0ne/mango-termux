#define _GNU_SOURCE
#include "termux/zink.h"

#include "termux/ahb.h"
#include "termux/gl_guard.h"

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <drm_fourcc.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <scenefx/render/fx_renderer/fx_renderer.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_buffer.h>
#include <wlr/util/log.h>

#ifndef EGL_PLATFORM_SURFACELESS_MESA
#define EGL_PLATFORM_SURFACELESS_MESA 0x31DD
#endif
#ifndef EGL_NO_CONFIG_KHR
#define EGL_NO_CONFIG_KHR ((EGLConfig)0)
#endif
#ifndef EGL_OPENGL_ES2_BIT
#define EGL_OPENGL_ES2_BIT 0x0004
#endif

static EGLDisplay zink_display = EGL_NO_DISPLAY;
static EGLConfig zink_config = EGL_NO_CONFIG_KHR;
static PFNEGLCREATEIMAGEKHRPROC zink_create_image;
static bool zink_active;

/*
 * The Mesa/Vulkan variables are needed only while mango creates its own EGL
 * context. Leaving them in the environment makes every child process use Zink
 * and the surfaceless platform too, which breaks GL clients such as Ghostty.
 */
struct zink_env {
	char *vk_icd;
	char *vk_driver_files;
	char *mesa_loader;
	char *gallium;
	char *egl_platform;
};

static char *save_env(const char *name) {
	const char *value = getenv(name);
	return value != NULL ? strdup(value) : NULL;
}

static void restore_env(const char *name, char *value) {
	if (value != NULL) {
		setenv(name, value, 1);
		free(value);
	} else {
		unsetenv(name);
	}
}

static void zink_env_save(struct zink_env *env) {
	env->vk_icd = save_env("VK_ICD_FILENAMES");
	env->vk_driver_files = save_env("VK_DRIVER_FILES");
	env->mesa_loader = save_env("MESA_LOADER_DRIVER_OVERRIDE");
	env->gallium = save_env("GALLIUM_DRIVER");
	env->egl_platform = save_env("EGL_PLATFORM");
}

static void zink_env_restore(struct zink_env *env) {
	restore_env("VK_ICD_FILENAMES", env->vk_icd);
	restore_env("VK_DRIVER_FILES", env->vk_driver_files);
	restore_env("MESA_LOADER_DRIVER_OVERRIDE", env->mesa_loader);
	restore_env("GALLIUM_DRIVER", env->gallium);
	restore_env("EGL_PLATFORM", env->egl_platform);
}

static void zink_env_apply(void) {
	const char *prefix = getenv("PREFIX");
	if (prefix == NULL || prefix[0] == '\0') {
		prefix = "/data/data/com.termux/files/usr";
	}

	char icd[PATH_MAX];
	int len = snprintf(icd, sizeof(icd),
		"%s/opt/mesa-kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json",
		prefix);
	if (len < 0 || (size_t)len >= sizeof(icd) ||
			access(icd, R_OK) != 0) {
		len = snprintf(icd, sizeof(icd),
			"%s/share/vulkan/icd.d/freedreno_icd.aarch64.json",
			prefix);
	}
	if (len > 0 && (size_t)len < sizeof(icd) && access(icd, R_OK) == 0) {
		setenv("VK_DRIVER_FILES", icd, 1);
		setenv("VK_ICD_FILENAMES", icd, 1);
	} else {
		wlr_log(WLR_ERROR,
			"Zink: Freedreno Vulkan ICD not found under %s", prefix);
	}

	setenv("MESA_LOADER_DRIVER_OVERRIDE", "zink", 1);
	setenv("GALLIUM_DRIVER", "zink", 1);
	setenv("EGL_PLATFORM", "surfaceless", 1);
}

static EGLImageKHR zink_ahb_egl_image(struct wlr_buffer *wlr_buffer) {
	struct wlr_dmabuf_attributes dmabuf = {0};
	if (!wlr_buffer ||
			!termux_ahb_buffer_get_dmabuf(wlr_buffer, &dmabuf)) {
		return EGL_NO_IMAGE_KHR;
	}
	if (dmabuf.width <= 0 || dmabuf.height <= 0 ||
			dmabuf.n_planes <= 0 ||
			dmabuf.n_planes > WLR_DMABUF_MAX_PLANES) {
		return EGL_NO_IMAGE_KHR;
	}
	for (int i = 0; i < dmabuf.n_planes; i++) {
		if (dmabuf.fd[i] < 0 || dmabuf.stride[i] == 0) {
			return EGL_NO_IMAGE_KHR;
		}
	}
	if (zink_display == EGL_NO_DISPLAY || zink_create_image == NULL) {
		return EGL_NO_IMAGE_KHR;
	}

	EGLint attribs[50];
	unsigned int atti = 0;
	attribs[atti++] = EGL_WIDTH;
	attribs[atti++] = dmabuf.width;
	attribs[atti++] = EGL_HEIGHT;
	attribs[atti++] = dmabuf.height;
	attribs[atti++] = EGL_LINUX_DRM_FOURCC_EXT;
	attribs[atti++] = dmabuf.format;

	struct {
		EGLint fd;
		EGLint offset;
		EGLint pitch;
		EGLint mod_lo;
		EGLint mod_hi;
	} attr_names[WLR_DMABUF_MAX_PLANES] = {
		{
			EGL_DMA_BUF_PLANE0_FD_EXT,
			EGL_DMA_BUF_PLANE0_OFFSET_EXT,
			EGL_DMA_BUF_PLANE0_PITCH_EXT,
			EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,
			EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT
		}, {
			EGL_DMA_BUF_PLANE1_FD_EXT,
			EGL_DMA_BUF_PLANE1_OFFSET_EXT,
			EGL_DMA_BUF_PLANE1_PITCH_EXT,
			EGL_DMA_BUF_PLANE1_MODIFIER_LO_EXT,
			EGL_DMA_BUF_PLANE1_MODIFIER_HI_EXT
		}, {
			EGL_DMA_BUF_PLANE2_FD_EXT,
			EGL_DMA_BUF_PLANE2_OFFSET_EXT,
			EGL_DMA_BUF_PLANE2_PITCH_EXT,
			EGL_DMA_BUF_PLANE2_MODIFIER_LO_EXT,
			EGL_DMA_BUF_PLANE2_MODIFIER_HI_EXT
		}, {
			EGL_DMA_BUF_PLANE3_FD_EXT,
			EGL_DMA_BUF_PLANE3_OFFSET_EXT,
			EGL_DMA_BUF_PLANE3_PITCH_EXT,
			EGL_DMA_BUF_PLANE3_MODIFIER_LO_EXT,
			EGL_DMA_BUF_PLANE3_MODIFIER_HI_EXT
		}
	};

	for (int i = 0; i < dmabuf.n_planes; i++) {
		attribs[atti++] = attr_names[i].fd;
		attribs[atti++] = dmabuf.fd[i];
		attribs[atti++] = attr_names[i].offset;
		attribs[atti++] = dmabuf.offset[i];
		attribs[atti++] = attr_names[i].pitch;
		attribs[atti++] = dmabuf.stride[i];
		if (dmabuf.modifier != DRM_FORMAT_MOD_INVALID) {
			attribs[atti++] = attr_names[i].mod_lo;
			attribs[atti++] = dmabuf.modifier & 0xFFFFFFFF;
			attribs[atti++] = attr_names[i].mod_hi;
			attribs[atti++] = dmabuf.modifier >> 32;
		}
	}

	attribs[atti++] = EGL_IMAGE_PRESERVED_KHR;
	attribs[atti++] = EGL_TRUE;
	attribs[atti++] = EGL_NONE;

	return zink_create_image(zink_display, EGL_NO_CONTEXT,
		EGL_LINUX_DMA_BUF_EXT, NULL, attribs);
}

static bool zink_egl_init(void) {
	zink_display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
	if (zink_display == EGL_NO_DISPLAY) {
		wlr_log(WLR_ERROR, "Zink: eglGetDisplay failed");
		return false;
	}

	EGLint major, minor;
	if (!eglInitialize(zink_display, &major, &minor)) {
		wlr_log(WLR_ERROR, "Zink: eglInitialize failed: 0x%x",
			eglGetError());
		zink_display = EGL_NO_DISPLAY;
		return false;
	}

	const char *vendor = eglQueryString(zink_display, EGL_VENDOR);
	wlr_log(WLR_INFO, "Zink: EGL %d.%d (%s)", major, minor,
		vendor ? vendor : "unknown");

	const char *exts = eglQueryString(zink_display, EGL_EXTENSIONS);
	if (exts == NULL || strstr(exts, "EGL_EXT_image_dma_buf_import") == NULL) {
		wlr_log(WLR_ERROR,
			"Zink: EGL_EXT_image_dma_buf_import is not supported");
		eglTerminate(zink_display);
		zink_display = EGL_NO_DISPLAY;
		return false;
	}

	if (!eglBindAPI(EGL_OPENGL_ES_API)) {
		wlr_log(WLR_ERROR, "Zink: eglBindAPI failed: 0x%x", eglGetError());
		eglTerminate(zink_display);
		zink_display = EGL_NO_DISPLAY;
		return false;
	}

	const EGLint config_attribs[] = {
		EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
		EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
		EGL_RED_SIZE, 8,
		EGL_GREEN_SIZE, 8,
		EGL_BLUE_SIZE, 8,
		EGL_ALPHA_SIZE, 8,
		EGL_NONE,
	};
	EGLint n = 0;
	if (eglChooseConfig(zink_display, config_attribs, &zink_config, 1, &n) &&
			n > 0) {
		wlr_log(WLR_INFO, "Zink: using EGL config");
	} else {
		zink_config = EGL_NO_CONFIG_KHR;
		wlr_log(WLR_INFO, "Zink: using configless EGL context");
	}

	zink_create_image = (PFNEGLCREATEIMAGEKHRPROC)
		eglGetProcAddress("eglCreateImageKHR");
	if (zink_create_image == NULL) {
		wlr_log(WLR_ERROR, "Zink: eglCreateImageKHR is unavailable");
		eglTerminate(zink_display);
		zink_display = EGL_NO_DISPLAY;
		return false;
	}

	return true;
}

struct wlr_renderer *termux_zink_renderer_create(void) {
	struct zink_env env;
	struct wlr_renderer *renderer = NULL;

	zink_active = false;
	zink_env_save(&env);
	zink_env_apply();

	if (!zink_egl_init()) {
		goto out;
	}

	const EGLint context_attribs[] = {
		EGL_CONTEXT_CLIENT_VERSION, 2,
		EGL_NONE,
	};
	EGLContext context = eglCreateContext(zink_display, zink_config,
		EGL_NO_CONTEXT, context_attribs);
	if (context == EGL_NO_CONTEXT) {
		wlr_log(WLR_ERROR, "Zink: eglCreateContext failed: 0x%x",
			eglGetError());
		eglTerminate(zink_display);
		zink_display = EGL_NO_DISPLAY;
		goto out;
	}

	fx_renderer_set_buffer_egl_image_provider(zink_ahb_egl_image);
	fx_renderer_set_buffer_dmabuf_provider(termux_ahb_buffer_get_dmabuf);

	renderer = fx_renderer_create_with_egl(zink_display, context);
	if (renderer == NULL) {
		wlr_log(WLR_ERROR, "Zink: FX renderer creation failed");
		fx_renderer_set_buffer_egl_image_provider(NULL);
		fx_renderer_set_buffer_dmabuf_provider(NULL);
	} else if (termux_gl_renderer_is_software() &&
			!termux_allow_software_renderer()) {
		const char *gl_renderer =
			(const char *)glGetString(GL_RENDERER);
		wlr_log(WLR_ERROR,
			"Zink: refusing software GL renderer \"%s\" (set %s=1 to allow)",
			gl_renderer ? gl_renderer : "unknown",
			"MANGO_TERMUX_ALLOW_SOFTWARE");
		fx_renderer_set_buffer_egl_image_provider(NULL);
		fx_renderer_set_buffer_dmabuf_provider(NULL);
		wlr_renderer_destroy(renderer);
		renderer = NULL;
		/*
		 * wlr_egl owned the display/context created above, so drop the
		 * stale handles instead of reusing freed EGL state.
		 */
		zink_display = EGL_NO_DISPLAY;
		zink_config = EGL_NO_CONFIG_KHR;
		zink_create_image = NULL;
	}

out:
	zink_env_restore(&env);
	zink_active = renderer != NULL;
	return renderer;
}

bool termux_zink_active(void) {
	return zink_active;
}
