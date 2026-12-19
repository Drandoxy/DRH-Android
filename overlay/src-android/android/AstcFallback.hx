package android;

#if android
import haxe.io.Bytes;

/**
	CPU decoding of the APK's ASTC textures, for the few GPUs that cannot read ASTC (no
	KHR_texture_compression_astc_ldr, e.g. Adreno 3xx). Every other GPU gets the ASTC data as it is.
	Arm's astcenc library (src-android/native/astcenc, Apache 2.0), built decompress-only.
**/
@:buildXml('
<files id="drh_astc" dir="@DRH_GAME@/src-android/native/astcenc">
	<compilerflag value="-std=c++14"/>
	<compilerflag value="-DASTCENC_DECOMPRESS_ONLY"/>
	<compilerflag value="-DASTCENC_NEON=1" if="HXCPP_ARM64"/>
	<compilerflag value="-DASTCENC_NEON=0" unless="HXCPP_ARM64"/>
	<compilerflag value="-DASTCENC_SVE=0"/>
	<compilerflag value="-DASTCENC_SSE=0"/>
	<compilerflag value="-DASTCENC_AVX=0"/>
	<compilerflag value="-DASTCENC_POPCNT=0"/>
	<compilerflag value="-DASTCENC_F16C=0"/>
	<file name="drh_astc.cpp"/>
	<file name="astcenc_averages_and_directions.cpp"/><file name="astcenc_block_sizes.cpp"/><file name="astcenc_color_quantize.cpp"/>
	<file name="astcenc_color_unquantize.cpp"/><file name="astcenc_compress_symbolic.cpp"/><file name="astcenc_compute_variance.cpp"/>
	<file name="astcenc_decompress_symbolic.cpp"/><file name="astcenc_diagnostic_trace.cpp"/><file name="astcenc_entry.cpp"/>
	<file name="astcenc_find_best_partitioning.cpp"/><file name="astcenc_ideal_endpoints_and_weights.cpp"/><file name="astcenc_image.cpp"/>
	<file name="astcenc_integer_sequence.cpp"/><file name="astcenc_mathlib.cpp"/><file name="astcenc_mathlib_softfloat.cpp"/>
	<file name="astcenc_partition_tables.cpp"/><file name="astcenc_percentile_tables.cpp"/><file name="astcenc_pick_best_endpoint_format.cpp"/>
	<file name="astcenc_quantization.cpp"/><file name="astcenc_symbolic_physical.cpp"/><file name="astcenc_weight_align.cpp"/>
	<file name="astcenc_weight_quant_xfer_tables.cpp"/>
</files>
<target id="haxe"><files id="drh_astc"/></target>
')
@:cppFileCode('extern "C" int drh_astc_decode(const unsigned char* data, int length, int width, int height, int block, unsigned char* out);')
class AstcFallback {
	/** RGBA pixels of one ASTC level (block 4 or 6), or null when decoding fails. **/
	public static function decode(data:Bytes, length:Int, width:Int, height:Int, block:Int):Bytes {
		var out = Bytes.alloc(width * height * 4);
		var result:Int = untyped __cpp__("drh_astc_decode((const unsigned char*){0}->b->getBase(), {1}, {2}, {3}, {4}, (unsigned char*){5}->b->getBase())",
			data, length, width, height, block, out);
		if (result != 0) {
			trace("AstcFallback: decode failed (" + result + ") for " + width + "x" + height);
			return null;
		}
		return out;
	}
}
#end
