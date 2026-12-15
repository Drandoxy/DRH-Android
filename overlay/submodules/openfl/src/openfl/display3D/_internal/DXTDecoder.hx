package openfl.display3D._internal;

import haxe.io.Bytes;

/**
	Decodes DXT1 and DXT5 (S3TC) blocks to RGBA8, for GPUs without S3TC support (most Android
	GPUs). Texture uses it when an ATF file carries only DXT data and the GPU cannot take it.
	The output costs four bytes a pixel instead of one (DXT5) or a half (DXT1).
**/
@:noCompletion class DXTDecoder
{
	public static function decode(src:Bytes, width:Int, height:Int, alpha:Bool):Bytes
	{
		var out = Bytes.alloc(width * height * 4);
		var blocksWide = (width + 3) >> 2;
		var blocksHigh = (height + 3) >> 2;
		var blockSize = alpha ? 16 : 8;
		var r = [0, 0, 0, 0];
		var g = [0, 0, 0, 0];
		var b = [0, 0, 0, 0];
		var a = [255, 255, 255, 255];
		var alphas = [0, 0, 0, 0, 0, 0, 0, 0];
		var pos = 0;

		for (by in 0...blocksHigh)
		{
			for (bx in 0...blocksWide)
			{
				if (pos + blockSize > src.length) return out;

				var alphaLow = 0;
				var alphaHigh = 0;
				var colorPos = pos;

				if (alpha)
				{
					var a0 = src.get(pos);
					var a1 = src.get(pos + 1);
					alphas[0] = a0;
					alphas[1] = a1;
					if (a0 > a1)
					{
						for (i in 1...7)
							alphas[i + 1] = Std.int(((7 - i) * a0 + i * a1) / 7);
					}
					else
					{
						for (i in 1...5)
							alphas[i + 1] = Std.int(((5 - i) * a0 + i * a1) / 5);
						alphas[6] = 0;
						alphas[7] = 255;
					}
					alphaLow = src.get(pos + 2) | (src.get(pos + 3) << 8) | (src.get(pos + 4) << 16);
					alphaHigh = src.get(pos + 5) | (src.get(pos + 6) << 8) | (src.get(pos + 7) << 16);
					colorPos = pos + 8;
				}

				var c0 = src.get(colorPos) | (src.get(colorPos + 1) << 8);
				var c1 = src.get(colorPos + 2) | (src.get(colorPos + 3) << 8);
				unpack565(c0, 0, r, g, b);
				unpack565(c1, 1, r, g, b);
				a[2] = 255;
				a[3] = 255;
				if (alpha || c0 > c1)
				{
					r[2] = Std.int((2 * r[0] + r[1]) / 3);
					g[2] = Std.int((2 * g[0] + g[1]) / 3);
					b[2] = Std.int((2 * b[0] + b[1]) / 3);
					r[3] = Std.int((r[0] + 2 * r[1]) / 3);
					g[3] = Std.int((g[0] + 2 * g[1]) / 3);
					b[3] = Std.int((b[0] + 2 * b[1]) / 3);
				}
				else
				{
					r[2] = (r[0] + r[1]) >> 1;
					g[2] = (g[0] + g[1]) >> 1;
					b[2] = (b[0] + b[1]) >> 1;
					r[3] = 0;
					g[3] = 0;
					b[3] = 0;
					a[3] = 0;
				}

				var indices = src.get(colorPos + 4) | (src.get(colorPos + 5) << 8) | (src.get(colorPos + 6) << 16) | (src.get(colorPos + 7) << 24);

				for (py in 0...4)
				{
					var y = (by << 2) + py;
					if (y >= height) break;
					for (px in 0...4)
					{
						var x = (bx << 2) + px;
						if (x >= width) continue;
						var texel = (py << 2) + px;
						var ci = (indices >>> (texel << 1)) & 3;
						var o = (y * width + x) << 2;
						out.set(o, r[ci]);
						out.set(o + 1, g[ci]);
						out.set(o + 2, b[ci]);
						if (alpha)
						{
							var ai = texel < 8 ? (alphaLow >> (texel * 3)) & 7 : (alphaHigh >> ((texel - 8) * 3)) & 7;
							out.set(o + 3, alphas[ai]);
						}
						else
						{
							out.set(o + 3, a[ci]);
						}
					}
				}

				pos += blockSize;
			}
		}

		return out;
	}

	static inline function unpack565(c:Int, i:Int, r:Array<Int>, g:Array<Int>, b:Array<Int>):Void
	{
		var r5 = (c >> 11) & 31;
		var g6 = (c >> 5) & 63;
		var b5 = c & 31;
		r[i] = (r5 << 3) | (r5 >> 2);
		g[i] = (g6 << 2) | (g6 >> 4);
		b[i] = (b5 << 3) | (b5 >> 2);
	}
}
