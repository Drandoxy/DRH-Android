// DRH Android: decodes the APK's ASTC textures to RGBA on the CPU, for the few GPUs without
// KHR_texture_compression_astc_ldr (OpenFL Texture.__uploadCompressedTextureFromByteArray).
// Uses Arm's astcenc library (Apache 2.0, LICENSE.txt here), built decompress-only.
#include "astcenc.h"
#include <mutex>

extern "C" int drh_astc_decode(const unsigned char* data, int length, int width, int height, int block, unsigned char* out)
{
	static astcenc_context* contexts[2] = { nullptr, nullptr };
	static std::mutex lock;
	std::lock_guard<std::mutex> guard(lock);
	int index = block == 6 ? 1 : 0;
	if (contexts[index] == nullptr)
	{
		astcenc_config config;
		if (astcenc_config_init(ASTCENC_PRF_LDR, block, block, 1, ASTCENC_PRE_FASTEST, ASTCENC_FLG_DECOMPRESS_ONLY, &config) != ASTCENC_SUCCESS)
		{
			return 1;
		}
		if (astcenc_context_alloc(&config, 1, &contexts[index], nullptr) != ASTCENC_SUCCESS)
		{
			contexts[index] = nullptr;
			return 2;
		}
	}
	astcenc_image image;
	image.dim_x = width;
	image.dim_y = height;
	image.dim_z = 1;
	image.data_type = ASTCENC_TYPE_U8;
	void* slices[1] = { out };
	image.data = slices;
	astcenc_swizzle swizzle = { ASTCENC_SWZ_R, ASTCENC_SWZ_G, ASTCENC_SWZ_B, ASTCENC_SWZ_A };
	astcenc_error result = astcenc_decompress_image(contexts[index], data, length, &image, &swizzle, 0);
	astcenc_decompress_reset(contexts[index]);
	return result == ASTCENC_SUCCESS ? 0 : 3;
}
