package openfl.display._internal;

#if (android && !flash)
import lime.utils.Float32Array;
import lime.utils.UInt16Array;
import openfl.display.BitmapData;
import openfl.display.DisplayObject;
import openfl.display.OpenGLRenderer;
import openfl.display.PixelSnapping;
import openfl.display.Shader;
import openfl.display.ShaderInput;
import openfl.display.ShaderParameter;
import openfl.display3D.Context3D;
import openfl.display3D.Context3DBlendFactor;
import openfl.display3D.IndexBuffer3D;
import openfl.display3D.VertexBuffer3D;
import openfl.geom.ColorTransform;
import openfl.geom.Matrix;

/**
 * DRH phone build: draws many bitmaps (Bitmap, a Shape's rasterised drawing, a text field's bitmap) in one GL
 * draw call instead of one call each. OpenFL's display list renderer sets a shader, its uniforms, a texture,
 * vertex buffers and then draws, for every single object: about 200 draws (2 500 GL calls) a frame in town,
 * most of the frame time on a phone, and far more under the emulator's GL pipe.
 *
 * Plain objects (the normal display shader, no filters, any blend mode, mask or scroll rect) are collected as
 * quads already transformed to clip space, with up to 8 textures per draw; any other GL work flushes them first
 * (Context3D calls `beforeState` on every state change, render target change, clear, present and draw), so
 * the drawing order and the masks, blend modes and scissor rects in effect stay exactly as before.
 */
@:access(openfl.display.BitmapData)
@:access(openfl.display.DisplayObject)
@:access(openfl.display.OpenGLRenderer)
@:access(openfl.display.Shader)
@:access(openfl.display.ShaderInput)
@:access(openfl.display.ShaderParameter)
@:access(openfl.display3D.Context3D)
@:access(openfl.display3D._internal.Context3DState)
@:access(openfl.display3D.VertexBuffer3D)
@:access(openfl.geom.ColorTransform)
@:access(openfl.geom.Matrix)
class Context3DBatch
{
	/** Off: every object draws on its own, as in stock OpenFL. **/
	public static var enabled = true;

	/** Off: shapes the GPU tessellator could draw (one draw call each) are rasterised once and batched. **/
	public static var gpuShapes = true;

	static inline final MAX_QUADS = 2048;
	static inline final SLOTS = 8;
	static inline final FLOATS = 14; // x, y, u, v, alpha, slot, mulR, mulG, mulB, hasColorTransform, offR, offG, offB, offA

	static var context:Context3D;
	static var renderer:OpenGLRenderer;
	static var shader:BatchShader;
	static var vertices:Float32Array;
	static var vertexBuffer:VertexBuffer3D;

	/**
	 * Each flush writes into a buffer the GPU is not reading. Rewriting one buffer that earlier draws of
	 * the frame still use makes mobile drivers (Adreno) copy it to fresh GPU memory on every flush: an
	 * allocation, a 458 KB copy and a free, 12-20 times a frame (about 40% of the main thread in town on
	 * a Snapdragon 8 Gen 3). Small flushes rotate through many small buffers, big ones through a few
	 * full-size ones, so a buffer is written again only after the GPU is long done with it.
	 */
	public static var ring = true;

	static inline final SMALL_QUADS = 256;
	static inline final SMALL_RING = 48;
	static inline final BIG_RING = 4;

	static var smallBuffers:Array<VertexBuffer3D> = [];
	static var bigBuffers:Array<VertexBuffer3D> = [];
	static var nextSmall = 0;
	static var nextBig = 0;
	static var indexBuffer:IndexBuffer3D;
	static var quads = 0;
	static var flushing = false;
	static var textures:Array<BitmapData> = [for (i in 0...SLOTS) null];
	static var smooths:Array<Bool> = [for (i in 0...SLOTS) false];
	static var slotCount = 0;

	// The blend factors of the waiting quads. The display list sets the blend mode back and forth between objects
	// (150 times a frame in town): only a quad that needs other factors draws the ones before it.
	static var sourceRGB:Context3DBlendFactor;
	static var destinationRGB:Context3DBlendFactor;
	static var sourceAlpha:Context3DBlendFactor;
	static var destinationAlpha:Context3DBlendFactor;
	static var multipliers:Array<Float> = [1, 1, 1, 1];
	static var offsets:Array<Float> = [0, 0, 0, 0];

	public static var draws = 0;

	/** Measuring: the kind of object being drawn now (set by the renderers), and whether quads wait. **/
	public static var drawing = "";

	public static inline function quadsWaiting():Bool
		return quads > 0 && !flushing;
	public static var batchedQuads = 0;

	/** Called by Context3D before anything changes GL state or draws: our quads must go first. **/
	public static inline function beforeState(context:Context3D, why:String):Void
	{
		if (quads > 0 && !flushing)
		{
			if (measure)
				reasons.set(why, (reasons.exists(why) ? reasons.get(why) : 0) + 1);
			flush();
		}
	}

	/** Counts why batches drew early (reasons); off in normal play (a map update per early draw). **/
	public static var measure = false;

	/** What made the batch draw early (measuring only): hook name -> count. **/
	public static var reasons:Map<String, Int> = new Map();

	static function note(what:String):Void
		reasons.set(what, (reasons.exists(what) ? reasons.get(what) : 0) + 1);

	public static function topReasons():String
	{
		var keys = [for (k in reasons.keys()) k];
		keys.sort(function(a, b) return reasons.get(b) - reasons.get(a));
		var out = [for (k in keys.slice(0, 14)) k + " " + reasons.get(k)];
		reasons = new Map();
		return out.join(", ");
	}

	/**
		Adds a bitmap of size `bitmapData.width` x `bitmapData.height` drawn with `transform` (object to stage)
		if it can be batched; returns false when the caller must draw it the normal way.
	**/
	public static function add(object:DisplayObject, renderer:OpenGLRenderer, bitmapData:BitmapData, transform:Matrix,
			pixelSnapping:PixelSnapping, smooth:Bool, scaleX:Float = 1, scaleY:Float = 1):Bool
	{
		if (!enabled || object.__worldShader != null || renderer.__context3D == null) return false;

		var context = renderer.__context3D;
		if (Context3DBatch.context != context)
		{
			if (!init(context)) return false;
		}

		#if android
		if (bitmapData.__uploadOwner == null && RenderStats.profile) bitmapData.__uploadOwner = object;
		#end
		var texture = bitmapData.getTexture(context);
		if (texture == null) return false;

		smooth = smooth && renderer.__allowSmoothing;

		var slot = slotFor(bitmapData, smooth, 1);
		Context3DBatch.renderer = renderer;

		// Object space to clip space, exactly as OpenGLRenderer.__getMatrix does it for one object.
		var m = Matrix.__pool.get();
		m.identity();
		m.scale(scaleX, scaleY);
		m.concat(transform);
		var values = renderer.__getMatrix(m, pixelSnapping);
		Matrix.__pool.release(m);
		var a = values[0], b = values[1], c = values[4], d = values[5], tx = values[12], ty = values[13];

		var w = bitmapData.width;
		var h = bitmapData.height;
		#if openfl_power_of_two
		var u = w / bitmapData.__textureWidth;
		var v = h / bitmapData.__textureHeight;
		#else
		var u = 1.0;
		var v = 1.0;
		#end

		var alpha = object.__worldAlpha * renderer.__worldAlpha;
		var ct = object.__worldColorTransform;
		var hasCT = ct != null && !ct.__isDefault(true);
		if (hasCT)
		{
			ct.__setArrays(multipliers, offsets);
		}

		var i = quads * 4 * FLOATS;
		vertex(i, tx, ty, 0, 0, alpha, slot, hasCT);
		vertex(i + FLOATS, a * w + tx, b * w + ty, u, 0, alpha, slot, hasCT);
		vertex(i + FLOATS * 2, c * h + tx, d * h + ty, 0, v, alpha, slot, hasCT);
		vertex(i + FLOATS * 3, a * w + c * h + tx, b * w + d * h + ty, u, v, alpha, slot, hasCT);
		quads++;
		batchedQuads++;
		return true;
	}

	/** Off: simple GPU-drawn shapes (SWF bitmap fills, flat fills) draw one call each, as in stock OpenFL. **/
	public static var shapes = false;

	/** Two triangles covering 0..1 (x, y, u, v), for rectangles placed by their matrix. **/
	public static var unitSquare:Float32Array = new Float32Array([0, 0, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 1, 0, 1, 0, 1, 1, 1, 1, 0, 1, 0, 1]);

	/** Biggest shape batched (triangles); larger ones are cheaper as their own draw. **/
	static inline final MAX_TRIANGLES = 256;

	/**
		Adds a shape's triangles: `count` vertices (x, y, u, v each, three per triangle) of `data` from float `start`,
		placed by `matrix` (OpenGLRenderer.__getMatrix), so a shape filled with a bitmap or colour no longer breaks
		the batch. Returns false when the caller must draw it the normal way.
	**/
	public static function addTriangles(renderer:OpenGLRenderer, bitmapData:BitmapData, matrix:Array<Float>, data:Float32Array, start:Int, count:Int,
			smooth:Bool, repeat:Bool, alpha:Float, ct:ColorTransform):Bool
	{
		if (!enabled || !shapes || data == null || count < 3 || start + count * 4 > data.length) return false;
		if (count > MAX_TRIANGLES * 3)
		{
			if (measure) note("refused: " + Std.int(count / 3) + " triangles");
			return false;
		}

		var context = renderer.__context3D;
		if (context == null || (Context3DBatch.context != context && !init(context))) return false;

		if (repeat)
		{
			// The batch clamps: only fills that never leave their bitmap
			var i = start + 2;
			var end = start + count * 4;
			while (i < end)
			{
				var u = data[i], v = data[i + 1];
				if (!(u >= -0.001 && u <= 1.001 && v >= -0.001 && v <= 1.001))
				{
					if (measure) note("refused: uv " + Math.round((u - 0.5) * bitmapData.width) + "," + Math.round((v - 0.5) * bitmapData.height) + " of " + bitmapData.width + "x" + bitmapData.height);
					return false;
				}
				i += 4;
			}
		}

		if (bitmapData.getTexture(context) == null) return false;

		var triangles = Std.int(count / 3);
		var slot = slotFor(bitmapData, smooth && renderer.__allowSmoothing, triangles);
		Context3DBatch.renderer = renderer;

		var a = matrix[0], b = matrix[1], c = matrix[4], d = matrix[5], tx = matrix[12], ty = matrix[13];
		alpha *= renderer.__worldAlpha;
		var hasCT = ct != null && !ct.__isDefault(true);
		if (hasCT) ct.__setArrays(multipliers, offsets);

		// One quad per triangle, its fourth corner on the third (the second half is empty)
		var out = quads * 4 * FLOATS;
		var from = start;
		for (t in 0...triangles)
		{
			for (corner in 0...4)
			{
				var at = corner == 3 ? from + 8 : from + corner * 4;
				var x = data[at], y = data[at + 1];
				vertex(out, a * x + c * y + tx, b * x + d * y + ty, data[at + 2], data[at + 3], alpha, slot, hasCT);
				out += FLOATS;
			}
			from += 12;
		}
		quads += triangles;
		return true;
	}

	/** The texture slot for `bitmapData`, with room for `count` more quads (draws the waiting ones when full). **/
	static function slotFor(bitmapData:BitmapData, smooth:Bool, count:Int):Int
	{
		var state = context.__state;
		if (quads > 0
			&& (state.blendSourceRGBFactor != sourceRGB
				|| state.blendDestinationRGBFactor != destinationRGB
				|| state.blendSourceAlphaFactor != sourceAlpha
				|| state.blendDestinationAlphaFactor != destinationAlpha))
		{
			if (measure) note("blend mode");
			flush();
		}
		if (quads + count > MAX_QUADS) flush();
		if (quads == 0)
		{
			sourceRGB = state.blendSourceRGBFactor;
			destinationRGB = state.blendDestinationRGBFactor;
			sourceAlpha = state.blendSourceAlphaFactor;
			destinationAlpha = state.blendDestinationAlphaFactor;
		}
		for (i in 0...slotCount)
		{
			if (textures[i] == bitmapData && smooths[i] == smooth) return i;
		}
		if (slotCount == SLOTS)
		{
			if (measure) reasons.set("8 textures", (reasons.exists("8 textures") ? reasons.get("8 textures") : 0) + 1);
			flush();
		}
		textures[slotCount] = bitmapData;
		smooths[slotCount] = smooth;
		return slotCount++;
	}

	static inline function vertex(i:Int, x:Float, y:Float, u:Float, v:Float, alpha:Float, slot:Int, hasCT:Bool):Void
	{
		vertices[i] = x;
		vertices[i + 1] = y;
		vertices[i + 2] = u;
		vertices[i + 3] = v;
		vertices[i + 4] = alpha;
		vertices[i + 5] = slot;
		if (hasCT)
		{
			vertices[i + 6] = multipliers[0];
			vertices[i + 7] = multipliers[1];
			vertices[i + 8] = multipliers[2];
			vertices[i + 9] = 1;
			vertices[i + 10] = offsets[0] / 255;
			vertices[i + 11] = offsets[1] / 255;
			vertices[i + 12] = offsets[2] / 255;
			vertices[i + 13] = offsets[3] / 255;
		}
		else
		{
			vertices[i + 6] = 1;
			vertices[i + 7] = 1;
			vertices[i + 8] = 1;
			vertices[i + 9] = 0;
			vertices[i + 10] = 0;
			vertices[i + 11] = 0;
			vertices[i + 12] = 0;
			vertices[i + 13] = 0;
		}
	}

	static function init(context:Context3D):Bool
	{
		Context3DBatch.context = context;
		quads = 0;
		slotCount = 0;
		vertices = new Float32Array(MAX_QUADS * 4 * FLOATS);
		vertexBuffer = context.createVertexBuffer(MAX_QUADS * 4, FLOATS, DYNAMIC_DRAW);
		var indices = new UInt16Array(MAX_QUADS * 6);
		for (q in 0...MAX_QUADS)
		{
			var i = q * 6, v = q * 4;
			indices[i] = v;
			indices[i + 1] = v + 1;
			indices[i + 2] = v + 2;
			indices[i + 3] = v + 1;
			indices[i + 4] = v + 3;
			indices[i + 5] = v + 2;
		}
		indexBuffer = context.createIndexBuffer(MAX_QUADS * 6);
		indexBuffer.uploadFromTypedArray(indices);
		// Room for a full batch once; flush() then only writes the used part.
		vertexBuffer.uploadFromTypedArray(vertices);
		smallBuffers = [];
		bigBuffers = [vertexBuffer];
		nextSmall = 0;
		nextBig = 0;
		shader = new BatchShader();
		return true;
	}

	/** Draws the collected quads now (also called at the end of each frame and by any other GL work). **/
	public static function flush():Void
	{
		if (quads == 0 || flushing) return;
		flushing = true;

		var renderer = Context3DBatch.renderer;
		var context = Context3DBatch.context;
		var state = context.__state;
		var nextSourceRGB = state.blendSourceRGBFactor;
		var nextDestinationRGB = state.blendDestinationRGBFactor;
		var nextSourceAlpha = state.blendSourceAlphaFactor;
		var nextDestinationAlpha = state.blendDestinationAlphaFactor;
		state.blendSourceRGBFactor = sourceRGB;
		state.blendDestinationRGBFactor = destinationRGB;
		state.blendSourceAlphaFactor = sourceAlpha;
		state.blendDestinationAlphaFactor = destinationAlpha;

		renderer.setShader(shader);
		var inputs:Array<ShaderInput<BitmapData>> = [shader.data.t0, shader.data.t1, shader.data.t2, shader.data.t3, shader.data.t4, shader.data.t5, shader.data.t6, shader.data.t7];
		for (i in 0...SLOTS)
		{
			var input = inputs[i];
			// Unused slots repeat slot 0, so every sampler has a valid texture.
			input.input = textures[i < slotCount ? i : 0];
			input.filter = smooths[i < slotCount ? i : 0] ? LINEAR : NEAREST;
			input.mipFilter = MIPNONE;
			input.wrap = CLAMP;
		}
		renderer.updateShader();

		var vertexBuffer = ring ? nextBuffer() : Context3DBatch.vertexBuffer;
		// Only the part in use (VertexBuffer3D.uploadFromTypedArray would send the whole 458 KB every time).
		context.__bindGLArrayBuffer(vertexBuffer.__id);
		context.gl.bufferSubData(context.gl.ARRAY_BUFFER, 0, vertices.subarray(0, quads * 4 * FLOATS));
		var data = shader.data;
		context.setVertexBufferAt((data.aPosition : ShaderParameter<Float>).index, vertexBuffer, 0, FLOAT_2);
		context.setVertexBufferAt((data.aTexCoord : ShaderParameter<Float>).index, vertexBuffer, 2, FLOAT_2);
		context.setVertexBufferAt((data.aAlphaSlot : ShaderParameter<Float>).index, vertexBuffer, 4, FLOAT_2);
		context.setVertexBufferAt((data.aMultiplier : ShaderParameter<Float>).index, vertexBuffer, 6, FLOAT_4);
		context.setVertexBufferAt((data.aOffset : ShaderParameter<Float>).index, vertexBuffer, 10, FLOAT_4);
		if (measure) note("slots " + slotCount);
		context.drawTriangles(indexBuffer, 0, quads * 2);
		draws++;

		renderer.__clearShader();
		state.blendSourceRGBFactor = nextSourceRGB;
		state.blendDestinationRGBFactor = nextDestinationRGB;
		state.blendSourceAlphaFactor = nextSourceAlpha;
		state.blendDestinationAlphaFactor = nextDestinationAlpha;

		for (i in 0...slotCount)
			textures[i] = null;
		slotCount = 0;
		quads = 0;
		flushing = false;
	}

	/** The next buffer of the ring that fits this flush, made the first time it is needed. **/
	static function nextBuffer():VertexBuffer3D
	{
		if (quads <= SMALL_QUADS)
		{
			if (nextSmall >= smallBuffers.length)
			{
				var made = context.createVertexBuffer(SMALL_QUADS * 4, FLOATS, DYNAMIC_DRAW);
				made.uploadFromTypedArray(vertices.subarray(0, SMALL_QUADS * 4 * FLOATS));
				smallBuffers.push(made);
			}
			var buffer = smallBuffers[nextSmall];
			nextSmall = (nextSmall + 1) % SMALL_RING;
			return buffer;
		}
		if (nextBig >= bigBuffers.length)
		{
			var made = context.createVertexBuffer(MAX_QUADS * 4, FLOATS, DYNAMIC_DRAW);
			made.uploadFromTypedArray(vertices);
			bigBuffers.push(made);
		}
		var buffer = bigBuffers[nextBig];
		nextBig = (nextBig + 1) % BIG_RING;
		return buffer;
	}

	/** The GL context was lost or replaced. **/
	public static function reset():Void
	{
		context = null;
		quads = 0;
		slotCount = 0;
	}
}

/** One shader for every batched quad: OpenFL's display shader, with the texture picked per vertex. **/
private class BatchShader extends Shader
{
	@:glVertexSource("attribute vec2 aPosition;
		attribute vec2 aTexCoord;
		attribute vec2 aAlphaSlot;
		attribute vec4 aMultiplier;
		attribute vec4 aOffset;

		varying vec2 vTexCoord;
		varying float vAlpha;
		varying float vSlot;
		varying vec4 vMultiplier;
		varying vec4 vOffset;

		void main(void) {
			vTexCoord = aTexCoord;
			vAlpha = aAlphaSlot.x;
			vSlot = aAlphaSlot.y;
			vMultiplier = aMultiplier;
			vOffset = aOffset;
			gl_Position = vec4(aPosition, 0.0, 1.0);
		}")
	@:glFragmentSource("varying vec2 vTexCoord;
		varying float vAlpha;
		varying float vSlot;
		varying vec4 vMultiplier;
		varying vec4 vOffset;

		uniform sampler2D t0;
		uniform sampler2D t1;
		uniform sampler2D t2;
		uniform sampler2D t3;
		uniform sampler2D t4;
		uniform sampler2D t5;
		uniform sampler2D t6;
		uniform sampler2D t7;

		void main(void) {
			vec4 color;
			if (vSlot < 0.5) color = texture2D(t0, vTexCoord);
			else if (vSlot < 1.5) color = texture2D(t1, vTexCoord);
			else if (vSlot < 2.5) color = texture2D(t2, vTexCoord);
			else if (vSlot < 3.5) color = texture2D(t3, vTexCoord);
			else if (vSlot < 4.5) color = texture2D(t4, vTexCoord);
			else if (vSlot < 5.5) color = texture2D(t5, vTexCoord);
			else if (vSlot < 6.5) color = texture2D(t6, vTexCoord);
			else color = texture2D(t7, vTexCoord);

			if (color.a == 0.0) {
				gl_FragColor = vec4(0.0, 0.0, 0.0, 0.0);
			} else if (vMultiplier.w > 0.5) {
				color = vec4(color.rgb / color.a, color.a);
				color = clamp(vOffset + vec4(color.rgb * vMultiplier.rgb, color.a), 0.0, 1.0);
				if (color.a > 0.0) {
					gl_FragColor = vec4(color.rgb * color.a * vAlpha, color.a * vAlpha);
				} else {
					gl_FragColor = vec4(0.0, 0.0, 0.0, 0.0);
				}
			} else {
				gl_FragColor = color * vAlpha;
			}
		}")
	public function new()
	{
		super();
	}
}
#end
