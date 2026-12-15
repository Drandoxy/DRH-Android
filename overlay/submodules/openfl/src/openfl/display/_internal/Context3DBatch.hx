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
	static var indexBuffer:IndexBuffer3D;
	static var quads = 0;
	static var flushing = false;
	static var textures:Array<BitmapData> = [for (i in 0...SLOTS) null];
	static var smooths:Array<Bool> = [for (i in 0...SLOTS) false];
	static var slotCount = 0;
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
			reasons.set(why, (reasons.exists(why) ? reasons.get(why) : 0) + 1);
			flush();
		}
	}

	/** What made the batch draw early (measuring only): hook name -> count. **/
	public static var reasons:Map<String, Int> = new Map();

	public static function topReasons():String
	{
		var out = [for (k in reasons.keys()) k + " " + reasons.get(k)];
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

		var texture = bitmapData.getTexture(context);
		if (texture == null) return false;

		smooth = smooth && renderer.__allowSmoothing;

		var slot = -1;
		for (i in 0...slotCount)
		{
			if (textures[i] == bitmapData && smooths[i] == smooth)
			{
				slot = i;
				break;
			}
		}
		if (slot < 0)
		{
			if (slotCount == SLOTS)
			{
				reasons.set("8 textures", (reasons.exists("8 textures") ? reasons.get("8 textures") : 0) + 1);
				flush();
			}
			slot = slotCount++;
			textures[slot] = bitmapData;
			smooths[slot] = smooth;
		}
		if (quads == MAX_QUADS)
		{
			flush();
			slot = slotCount++;
			textures[slot] = bitmapData;
			smooths[slot] = smooth;
		}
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

		// Only the part in use (VertexBuffer3D.uploadFromTypedArray would send the whole 458 KB every time).
		context.__bindGLArrayBuffer(vertexBuffer.__id);
		context.gl.bufferSubData(context.gl.ARRAY_BUFFER, 0, vertices.subarray(0, quads * 4 * FLOATS));
		var data = shader.data;
		context.setVertexBufferAt((data.aPosition : ShaderParameter<Float>).index, vertexBuffer, 0, FLOAT_2);
		context.setVertexBufferAt((data.aTexCoord : ShaderParameter<Float>).index, vertexBuffer, 2, FLOAT_2);
		context.setVertexBufferAt((data.aAlphaSlot : ShaderParameter<Float>).index, vertexBuffer, 4, FLOAT_2);
		context.setVertexBufferAt((data.aMultiplier : ShaderParameter<Float>).index, vertexBuffer, 6, FLOAT_4);
		context.setVertexBufferAt((data.aOffset : ShaderParameter<Float>).index, vertexBuffer, 10, FLOAT_4);
		context.drawTriangles(indexBuffer, 0, quads * 2);
		draws++;

		renderer.__clearShader();

		for (i in 0...slotCount)
			textures[i] = null;
		slotCount = 0;
		quads = 0;
		flushing = false;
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
