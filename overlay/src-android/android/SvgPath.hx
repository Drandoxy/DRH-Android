package android;

#if android
import flash.Vector;
import flash.display.GraphicsPathCommand;

/** A small SVG path-data reader (M L H V C S Q T Z, absolute and relative) for Graphics.drawPath. **/
class SvgPath {
	public var commands(default, null) = new Vector<Int>();
	public var data(default, null) = new Vector<Float>();

	function new() {}

	/** Path data scaled by `scale`, then moved by (dx, dy). **/
	public static function parse(d:String, scale:Float = 1, dx:Float = 0, dy:Float = 0):SvgPath {
		var out = new SvgPath();
		var tokens = ~/([MmLlHhVvCcSsQqTtZz])|(-?\d*\.?\d+(?:[eE][-+]?\d+)?)/g;
		var list:Array<String> = [];
		var rest = d;
		while (tokens.match(rest)) {
			list.push(tokens.matched(0));
			rest = tokens.matchedRight();
		}
		var i = 0;
		var command = "";
		var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
		var lastCx = 0.0, lastCy = 0.0, lastKind = "";
		inline function num():Float return Std.parseFloat(list[i++]);
		function moveTo(px:Float, py:Float) {
			out.commands.push(GraphicsPathCommand.MOVE_TO);
			out.data.push(px * scale + dx);
			out.data.push(py * scale + dy);
		}
		function lineTo(px:Float, py:Float) {
			out.commands.push(GraphicsPathCommand.LINE_TO);
			out.data.push(px * scale + dx);
			out.data.push(py * scale + dy);
		}
		function cubic(c1x:Float, c1y:Float, c2x:Float, c2y:Float, px:Float, py:Float) {
			out.commands.push(GraphicsPathCommand.CUBIC_CURVE_TO);
			for (v in [c1x, c1y, c2x, c2y, px, py]) out.data.push(v);
			var n = out.data.length;
			for (j in 0...3) {
				out.data[n - 6 + j * 2] = out.data[n - 6 + j * 2] * scale + dx;
				out.data[n - 5 + j * 2] = out.data[n - 5 + j * 2] * scale + dy;
			}
		}
		function quad(cx:Float, cy:Float, px:Float, py:Float) {
			out.commands.push(GraphicsPathCommand.CURVE_TO);
			out.data.push(cx * scale + dx);
			out.data.push(cy * scale + dy);
			out.data.push(px * scale + dx);
			out.data.push(py * scale + dy);
		}
		while (i < list.length) {
			var token = list[i];
			if (~/^[A-Za-z]$/.match(token)) {
				command = token;
				i++;
			}
			var rel = command.toLowerCase() == command;
			var ox = rel ? x : 0.0, oy = rel ? y : 0.0;
			switch (command.toUpperCase()) {
				case "M":
					x = ox + num(); y = oy + num();
					startX = x; startY = y;
					moveTo(x, y);
					command = rel ? "l" : "L"; // further pairs are lines
					lastKind = "";
				case "L":
					x = ox + num(); y = oy + num();
					lineTo(x, y);
					lastKind = "";
				case "H":
					x = ox + num();
					lineTo(x, y);
					lastKind = "";
				case "V":
					y = (rel ? y : 0.0) + num();
					lineTo(x, y);
					lastKind = "";
				case "C":
					var c1x = ox + num(), c1y = oy + num(), c2x = ox + num(), c2y = oy + num();
					x = ox + num(); y = oy + num();
					cubic(c1x, c1y, c2x, c2y, x, y);
					lastCx = c2x; lastCy = c2y; lastKind = "C";
				case "S":
					var c1x = lastKind == "C" ? 2 * x - lastCx : x, c1y = lastKind == "C" ? 2 * y - lastCy : y;
					var c2x = ox + num(), c2y = oy + num();
					x = ox + num(); y = oy + num();
					cubic(c1x, c1y, c2x, c2y, x, y);
					lastCx = c2x; lastCy = c2y; lastKind = "C";
				case "Q":
					var cx = ox + num(), cy = oy + num();
					x = ox + num(); y = oy + num();
					quad(cx, cy, x, y);
					lastCx = cx; lastCy = cy; lastKind = "Q";
				case "T":
					var cx = lastKind == "Q" ? 2 * x - lastCx : x, cy = lastKind == "Q" ? 2 * y - lastCy : y;
					x = ox + num(); y = oy + num();
					quad(cx, cy, x, y);
					lastCx = cx; lastCy = cy; lastKind = "Q";
				case "Z":
					lineTo(startX, startY);
					x = startX; y = startY;
					lastKind = "";
				default:
					i++; // unknown: skip
			}
		}
		return out;
	}
}
#end
