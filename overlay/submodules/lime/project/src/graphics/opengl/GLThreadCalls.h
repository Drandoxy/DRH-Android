#ifndef LIME_GRAPHICS_OPENGL_GL_THREAD_CALLS_H
#define LIME_GRAPHICS_OPENGL_GL_THREAD_CALLS_H

// The OpenGL calls of a file that includes this go through GLThread. Include it last.

#include "GLThread.h"

#ifdef LIME_GL_THREAD

#include <atomic>

namespace lime { namespace glt {

	// What the wrappers need to know of the state, followed on the application's thread
	struct Names {

		GLuint banks[2][64];
		std::atomic<bool> ready[2];
		bool asked[2];
		int bank;
		int left;

	};

	struct State {

		GLuint arrayBuffer;
		GLuint elementBuffer;
		int unpackAlignment = 4;
		// Rows or pixels skipped in the source: its size isn't worked out
		bool unpackOther;
		// The attributes read from the application's memory as the call draws
		uint32_t clientAttributes;
		// Names made ahead, so that making an object needn't wait for the thread: one bank is used while the
		// thread fills the other
		Names names[4];
		void* namesContext;

	};

	extern State state;

	typedef void (*GenCall) (GLsizei, GLuint*);

	inline void Fill (Names& names, int bank, GenCall call) {

		if (names.asked[bank]) return;
		names.asked[bank] = true;
		GLuint* out = names.banks[bank];
		std::atomic<bool>* ready = &names.ready[bank];
		GLThread::Post ([=] { call (64, out); ready->store (true); });

	}

	inline void Generate (int kind, GenCall call, GLsizei n, GLuint* out) {

		if (!GLThread::active) { call (n, out); return; }
		void* context = GLThread::Context ();
		if (state.namesContext != context) {

			// The names belong to the context they were made in
			GLThread::Sync (NULL, [] {});
			state.namesContext = context;
			for (int i = 0; i < 4; i++) {

				Names& names = state.names[i];
				names.bank = names.left = 0;
				names.ready[0] = names.ready[1] = false;
				names.asked[0] = names.asked[1] = false;

			}

		}
		Names& names = state.names[kind];
		for (GLsizei i = 0; i < n; i++) {

			if (!names.left) {

				// the bank just emptied may be filled again, the other one is next
				names.asked[names.bank] = false;
				names.ready[names.bank] = false;
				names.bank ^= 1;
				Fill (names, names.bank, call);
				if (!names.ready[names.bank].load ()) GLThread::Sync ("Gen", [] {});
				names.left = 64;

			}
			out[i] = names.banks[names.bank][64 - names.left--];
			if (names.left == 48) Fill (names, names.bank ^ 1, call);

		}

	}

	inline void GenBuffers (GLsizei n, GLuint* out) { Generate (0, ::glGenBuffers, n, out); }
	inline void GenTextures (GLsizei n, GLuint* out) { Generate (1, ::glGenTextures, n, out); }
	inline void GenFramebuffers (GLsizei n, GLuint* out) { Generate (2, ::glGenFramebuffers, n, out); }
	inline void GenRenderbuffers (GLsizei n, GLuint* out) { Generate (3, ::glGenRenderbuffers, n, out); }

	inline void BindBuffer (GLenum target, GLuint buffer) {

		if (target == GL_ARRAY_BUFFER) state.arrayBuffer = buffer;
		else if (target == GL_ELEMENT_ARRAY_BUFFER) state.elementBuffer = buffer;
		if (!GLThread::active) { ::glBindBuffer (target, buffer); return; }
		GLThread::Post ([=] { ::glBindBuffer (target, buffer); });

	}

	inline void DeleteBuffers (GLsizei n, const GLuint* names) {

		for (GLsizei i = 0; i < n; i++) {

			if (names[i] == state.arrayBuffer) state.arrayBuffer = 0;
			if (names[i] == state.elementBuffer) state.elementBuffer = 0;

		}
		if (!GLThread::active) { ::glDeleteBuffers (n, names); return; }
		GLThread::PostData (names, n * sizeof (GLuint), [=] (const void* d) { ::glDeleteBuffers (n, (const GLuint*)d); });

	}

	inline void PixelStorei (GLenum name, GLint value) {

		if (name == GL_UNPACK_ALIGNMENT) state.unpackAlignment = value;
		else if (name != GL_PACK_ALIGNMENT && value != 0) state.unpackOther = true;
		if (!GLThread::active) { ::glPixelStorei (name, value); return; }
		GLThread::Post ([=] { ::glPixelStorei (name, value); });

	}

	inline void VertexAttribPointer (GLuint index, GLint size, GLenum type, GLboolean normalized, GLsizei stride, const void* pointer) {

		uint32_t bit = index < 32 ? 1u << index : 0;
		if (state.arrayBuffer == 0 && pointer) state.clientAttributes |= bit;
		else state.clientAttributes &= ~bit;
		if (!GLThread::active) { ::glVertexAttribPointer (index, size, type, normalized, stride, pointer); return; }
		GLThread::Post ([=] { ::glVertexAttribPointer (index, size, type, normalized, stride, pointer); });

	}

	inline void DrawArrays (GLenum mode, GLint first, GLsizei count) {

		if (!GLThread::active) { ::glDrawArrays (mode, first, count); return; }
		if (state.clientAttributes) { GLThread::Sync ("DrawArrays", [=] { ::glDrawArrays (mode, first, count); }); return; }
		GLThread::Post ([=] { ::glDrawArrays (mode, first, count); });

	}

	inline void DrawElements (GLenum mode, GLsizei count, GLenum type, const void* indices) {

		if (!GLThread::active) { ::glDrawElements (mode, count, type, indices); return; }
		if (state.clientAttributes || !state.elementBuffer) { GLThread::Sync ("DrawElements", [=] { ::glDrawElements (mode, count, type, indices); }); return; }
		GLThread::Post ([=] { ::glDrawElements (mode, count, type, indices); });

	}

	inline void BufferData (GLenum target, GLsizeiptr size, const void* data, GLenum usage) {

		if (!GLThread::active) { ::glBufferData (target, size, data, usage); return; }
		if (!data) { GLThread::Post ([=] { ::glBufferData (target, size, NULL, usage); }); return; }
		GLThread::PostData (data, size, [=] (const void* d) { ::glBufferData (target, size, d, usage); });

	}

	inline void BufferSubData (GLenum target, GLintptr offset, GLsizeiptr size, const void* data) {

		if (!GLThread::active || !data) { if (!GLThread::active) ::glBufferSubData (target, offset, size, data); return; }
		GLThread::PostData (data, size, [=] (const void* d) { ::glBufferSubData (target, offset, size, d); });

	}

	// The bytes glTexImage2D reads, or 0 when they aren't known
	inline size_t PixelBytes (GLsizei width, GLsizei height, GLenum format, GLenum type) {

		if (state.unpackOther || width <= 0 || height <= 0) return 0;
		size_t pixel = 0;
		if (type == GL_UNSIGNED_BYTE) {

			if (format == GL_RGBA || format == 0x80E1 /* BGRA */) pixel = 4;
			else if (format == GL_RGB) pixel = 3;
			else if (format == GL_LUMINANCE_ALPHA) pixel = 2;
			else if (format == GL_ALPHA || format == GL_LUMINANCE || format == 0x1903 /* RED */) pixel = 1;

		} else if (type == GL_UNSIGNED_SHORT_5_6_5 || type == GL_UNSIGNED_SHORT_4_4_4_4 || type == GL_UNSIGNED_SHORT_5_5_5_1) pixel = 2;
		size_t align = state.unpackAlignment;
		size_t row = (width * pixel + align - 1) / align * align;
		return pixel ? row * (height - 1) + width * pixel : 0;

	}

	inline void TexImage2D (GLenum target, GLint level, GLint internal, GLsizei width, GLsizei height, GLint border, GLenum format, GLenum type, const void* data) {

		if (!GLThread::active) { ::glTexImage2D (target, level, internal, width, height, border, format, type, data); return; }
		if (!data) { GLThread::Post ([=] { ::glTexImage2D (target, level, internal, width, height, border, format, type, NULL); }); return; }
		size_t size = PixelBytes (width, height, format, type);
		if (!size) { GLThread::Sync ("TexImage2D", [=] { ::glTexImage2D (target, level, internal, width, height, border, format, type, data); }); return; }
		GLThread::PostData (data, size, [=] (const void* d) { ::glTexImage2D (target, level, internal, width, height, border, format, type, d); });

	}

	inline void TexSubImage2D (GLenum target, GLint level, GLint x, GLint y, GLsizei width, GLsizei height, GLenum format, GLenum type, const void* data) {

		if (!GLThread::active) { ::glTexSubImage2D (target, level, x, y, width, height, format, type, data); return; }
		size_t size = data ? PixelBytes (width, height, format, type) : 0;
		if (!size) { GLThread::Sync ("TexSubImage2D", [=] { ::glTexSubImage2D (target, level, x, y, width, height, format, type, data); }); return; }
		GLThread::PostData (data, size, [=] (const void* d) { ::glTexSubImage2D (target, level, x, y, width, height, format, type, d); });

	}

	inline void CompressedTexImage2D (GLenum target, GLint level, GLenum internal, GLsizei width, GLsizei height, GLint border, GLsizei size, const void* data) {

		if (!GLThread::active) { ::glCompressedTexImage2D (target, level, internal, width, height, border, size, data); return; }
		if (!data) { GLThread::Post ([=] { ::glCompressedTexImage2D (target, level, internal, width, height, border, size, NULL); }); return; }
		GLThread::PostData (data, size, [=] (const void* d) { ::glCompressedTexImage2D (target, level, internal, width, height, border, size, d); });

	}

	inline void CompressedTexSubImage2D (GLenum target, GLint level, GLint x, GLint y, GLsizei width, GLsizei height, GLenum format, GLsizei size, const void* data) {

		if (!GLThread::active) { ::glCompressedTexSubImage2D (target, level, x, y, width, height, format, size, data); return; }
		if (!data) return;
		GLThread::PostData (data, size, [=] (const void* d) { ::glCompressedTexSubImage2D (target, level, x, y, width, height, format, size, d); });

	}

	inline void ActiveTexture (GLenum texture) { if (!GLThread::active) { ::glActiveTexture (texture); return; } GLThread::Post ([=] { ::glActiveTexture (texture); }); }
	inline void AttachShader (GLuint program, GLuint shader) { if (!GLThread::active) { ::glAttachShader (program, shader); return; } GLThread::Post ([=] { ::glAttachShader (program, shader); }); }
	inline void BindAttribLocation (GLuint program, GLuint index, const GLchar *name) { if (!GLThread::active) { ::glBindAttribLocation (program, index, name); return; } GLThread::Sync ("BindAttribLocation", [=] { ::glBindAttribLocation (program, index, name); }); }
	inline void BindFramebuffer (GLenum target, GLuint framebuffer) { if (!GLThread::active) { ::glBindFramebuffer (target, framebuffer); return; } GLThread::Post ([=] { ::glBindFramebuffer (target, framebuffer); }); }
	inline void BindRenderbuffer (GLenum target, GLuint renderbuffer) { if (!GLThread::active) { ::glBindRenderbuffer (target, renderbuffer); return; } GLThread::Post ([=] { ::glBindRenderbuffer (target, renderbuffer); }); }
	inline void BindTexture (GLenum target, GLuint texture) { if (!GLThread::active) { ::glBindTexture (target, texture); return; } GLThread::Post ([=] { ::glBindTexture (target, texture); }); }
	inline void BlendColor (GLfloat red, GLfloat green, GLfloat blue, GLfloat alpha) { if (!GLThread::active) { ::glBlendColor (red, green, blue, alpha); return; } GLThread::Post ([=] { ::glBlendColor (red, green, blue, alpha); }); }
	inline void BlendEquation (GLenum mode) { if (!GLThread::active) { ::glBlendEquation (mode); return; } GLThread::Post ([=] { ::glBlendEquation (mode); }); }
	inline void BlendEquationSeparate (GLenum modeRGB, GLenum modeAlpha) { if (!GLThread::active) { ::glBlendEquationSeparate (modeRGB, modeAlpha); return; } GLThread::Post ([=] { ::glBlendEquationSeparate (modeRGB, modeAlpha); }); }
	inline void BlendFunc (GLenum sfactor, GLenum dfactor) { if (!GLThread::active) { ::glBlendFunc (sfactor, dfactor); return; } GLThread::Post ([=] { ::glBlendFunc (sfactor, dfactor); }); }
	inline void BlendFuncSeparate (GLenum sfactorRGB, GLenum dfactorRGB, GLenum sfactorAlpha, GLenum dfactorAlpha) { if (!GLThread::active) { ::glBlendFuncSeparate (sfactorRGB, dfactorRGB, sfactorAlpha, dfactorAlpha); return; } GLThread::Post ([=] { ::glBlendFuncSeparate (sfactorRGB, dfactorRGB, sfactorAlpha, dfactorAlpha); }); }
	inline GLenum CheckFramebufferStatus (GLenum target) { if (!GLThread::active) return ::glCheckFramebufferStatus (target); GLenum result; GLThread::Sync ("CheckFramebufferStatus", [&] { result = ::glCheckFramebufferStatus (target); }); return result; }
	inline void Clear (GLbitfield mask) { if (!GLThread::active) { ::glClear (mask); return; } GLThread::Post ([=] { ::glClear (mask); }); }
	inline void ClearColor (GLfloat red, GLfloat green, GLfloat blue, GLfloat alpha) { if (!GLThread::active) { ::glClearColor (red, green, blue, alpha); return; } GLThread::Post ([=] { ::glClearColor (red, green, blue, alpha); }); }
	inline void ClearDepthf (GLfloat d) { if (!GLThread::active) { ::glClearDepthf (d); return; } GLThread::Post ([=] { ::glClearDepthf (d); }); }
	inline void ClearStencil (GLint s) { if (!GLThread::active) { ::glClearStencil (s); return; } GLThread::Post ([=] { ::glClearStencil (s); }); }
	inline void ColorMask (GLboolean red, GLboolean green, GLboolean blue, GLboolean alpha) { if (!GLThread::active) { ::glColorMask (red, green, blue, alpha); return; } GLThread::Post ([=] { ::glColorMask (red, green, blue, alpha); }); }
	inline void CompileShader (GLuint shader) { if (!GLThread::active) { ::glCompileShader (shader); return; } GLThread::Post ([=] { ::glCompileShader (shader); }); }
	inline void CopyTexImage2D (GLenum target, GLint level, GLenum internalformat, GLint x, GLint y, GLsizei width, GLsizei height, GLint border) { if (!GLThread::active) { ::glCopyTexImage2D (target, level, internalformat, x, y, width, height, border); return; } GLThread::Post ([=] { ::glCopyTexImage2D (target, level, internalformat, x, y, width, height, border); }); }
	inline void CopyTexSubImage2D (GLenum target, GLint level, GLint xoffset, GLint yoffset, GLint x, GLint y, GLsizei width, GLsizei height) { if (!GLThread::active) { ::glCopyTexSubImage2D (target, level, xoffset, yoffset, x, y, width, height); return; } GLThread::Post ([=] { ::glCopyTexSubImage2D (target, level, xoffset, yoffset, x, y, width, height); }); }
	inline GLuint CreateProgram () { if (!GLThread::active) return ::glCreateProgram (); GLuint result; GLThread::Sync ("CreateProgram", [&] { result = ::glCreateProgram (); }); return result; }
	inline GLuint CreateShader (GLenum type) { if (!GLThread::active) return ::glCreateShader (type); GLuint result; GLThread::Sync ("CreateShader", [&] { result = ::glCreateShader (type); }); return result; }
	inline void CullFace (GLenum mode) { if (!GLThread::active) { ::glCullFace (mode); return; } GLThread::Post ([=] { ::glCullFace (mode); }); }
	inline void DeleteFramebuffers (GLsizei n, const GLuint *framebuffers) { if (!GLThread::active) { ::glDeleteFramebuffers (n, framebuffers); return; } GLThread::PostData (framebuffers, n * 4, [=] (const void* d) { ::glDeleteFramebuffers (n, (const GLuint*)d); }); }
	inline void DeleteProgram (GLuint program) { if (!GLThread::active) { ::glDeleteProgram (program); return; } GLThread::Post ([=] { ::glDeleteProgram (program); }); }
	inline void DeleteRenderbuffers (GLsizei n, const GLuint *renderbuffers) { if (!GLThread::active) { ::glDeleteRenderbuffers (n, renderbuffers); return; } GLThread::PostData (renderbuffers, n * 4, [=] (const void* d) { ::glDeleteRenderbuffers (n, (const GLuint*)d); }); }
	inline void DeleteShader (GLuint shader) { if (!GLThread::active) { ::glDeleteShader (shader); return; } GLThread::Post ([=] { ::glDeleteShader (shader); }); }
	inline void DeleteTextures (GLsizei n, const GLuint *textures) { if (!GLThread::active) { ::glDeleteTextures (n, textures); return; } GLThread::PostData (textures, n * 4, [=] (const void* d) { ::glDeleteTextures (n, (const GLuint*)d); }); }
	inline void DepthFunc (GLenum func) { if (!GLThread::active) { ::glDepthFunc (func); return; } GLThread::Post ([=] { ::glDepthFunc (func); }); }
	inline void DepthMask (GLboolean flag) { if (!GLThread::active) { ::glDepthMask (flag); return; } GLThread::Post ([=] { ::glDepthMask (flag); }); }
	inline void DepthRangef (GLfloat n, GLfloat f) { if (!GLThread::active) { ::glDepthRangef (n, f); return; } GLThread::Post ([=] { ::glDepthRangef (n, f); }); }
	inline void DetachShader (GLuint program, GLuint shader) { if (!GLThread::active) { ::glDetachShader (program, shader); return; } GLThread::Post ([=] { ::glDetachShader (program, shader); }); }
	inline void Disable (GLenum cap) { if (!GLThread::active) { ::glDisable (cap); return; } GLThread::Post ([=] { ::glDisable (cap); }); }
	inline void DisableVertexAttribArray (GLuint index) { if (!GLThread::active) { ::glDisableVertexAttribArray (index); return; } GLThread::Post ([=] { ::glDisableVertexAttribArray (index); }); }
	inline void Enable (GLenum cap) { if (!GLThread::active) { ::glEnable (cap); return; } GLThread::Post ([=] { ::glEnable (cap); }); }
	inline void EnableVertexAttribArray (GLuint index) { if (!GLThread::active) { ::glEnableVertexAttribArray (index); return; } GLThread::Post ([=] { ::glEnableVertexAttribArray (index); }); }
	inline void Finish () { if (!GLThread::active) { ::glFinish (); return; } GLThread::Sync ("Finish", [=] { ::glFinish (); }); }
	inline void Flush () { if (!GLThread::active) { ::glFlush (); return; } GLThread::Post ([=] { ::glFlush (); }); }
	inline void FramebufferRenderbuffer (GLenum target, GLenum attachment, GLenum renderbuffertarget, GLuint renderbuffer) { if (!GLThread::active) { ::glFramebufferRenderbuffer (target, attachment, renderbuffertarget, renderbuffer); return; } GLThread::Post ([=] { ::glFramebufferRenderbuffer (target, attachment, renderbuffertarget, renderbuffer); }); }
	inline void FramebufferTexture2D (GLenum target, GLenum attachment, GLenum textarget, GLuint texture, GLint level) { if (!GLThread::active) { ::glFramebufferTexture2D (target, attachment, textarget, texture, level); return; } GLThread::Post ([=] { ::glFramebufferTexture2D (target, attachment, textarget, texture, level); }); }
	inline void FrontFace (GLenum mode) { if (!GLThread::active) { ::glFrontFace (mode); return; } GLThread::Post ([=] { ::glFrontFace (mode); }); }
	inline void GenerateMipmap (GLenum target) { if (!GLThread::active) { ::glGenerateMipmap (target); return; } GLThread::Post ([=] { ::glGenerateMipmap (target); }); }
	inline void GetActiveAttrib (GLuint program, GLuint index, GLsizei bufSize, GLsizei *length, GLint *size, GLenum *type, GLchar *name) { if (!GLThread::active) { ::glGetActiveAttrib (program, index, bufSize, length, size, type, name); return; } GLThread::Sync ("GetActiveAttrib", [=] { ::glGetActiveAttrib (program, index, bufSize, length, size, type, name); }); }
	inline void GetActiveUniform (GLuint program, GLuint index, GLsizei bufSize, GLsizei *length, GLint *size, GLenum *type, GLchar *name) { if (!GLThread::active) { ::glGetActiveUniform (program, index, bufSize, length, size, type, name); return; } GLThread::Sync ("GetActiveUniform", [=] { ::glGetActiveUniform (program, index, bufSize, length, size, type, name); }); }
	inline void GetAttachedShaders (GLuint program, GLsizei maxCount, GLsizei *count, GLuint *shaders) { if (!GLThread::active) { ::glGetAttachedShaders (program, maxCount, count, shaders); return; } GLThread::Sync ("GetAttachedShaders", [=] { ::glGetAttachedShaders (program, maxCount, count, shaders); }); }
	inline GLint GetAttribLocation (GLuint program, const GLchar *name) { if (!GLThread::active) return ::glGetAttribLocation (program, name); GLint result; GLThread::Sync ("GetAttribLocation", [&] { result = ::glGetAttribLocation (program, name); }); return result; }
	inline void GetBooleanv (GLenum pname, GLboolean *data) { if (!GLThread::active) { ::glGetBooleanv (pname, data); return; } GLThread::Sync ("GetBooleanv", [=] { ::glGetBooleanv (pname, data); }); }
	inline void GetBufferParameteriv (GLenum target, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetBufferParameteriv (target, pname, params); return; } GLThread::Sync ("GetBufferParameteriv", [=] { ::glGetBufferParameteriv (target, pname, params); }); }
	inline GLenum GetError () { if (!GLThread::active) return ::glGetError (); GLenum result; GLThread::Sync ("GetError", [&] { result = ::glGetError (); }); return result; }
	inline void GetFloatv (GLenum pname, GLfloat *data) { if (!GLThread::active) { ::glGetFloatv (pname, data); return; } GLThread::Sync ("GetFloatv", [=] { ::glGetFloatv (pname, data); }); }
	inline void GetFramebufferAttachmentParameteriv (GLenum target, GLenum attachment, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetFramebufferAttachmentParameteriv (target, attachment, pname, params); return; } GLThread::Sync ("GetFramebufferAttachmentParameteriv", [=] { ::glGetFramebufferAttachmentParameteriv (target, attachment, pname, params); }); }
	inline void GetIntegerv (GLenum pname, GLint *data) { if (!GLThread::active) { ::glGetIntegerv (pname, data); return; } GLThread::Sync ("GetIntegerv", [=] { ::glGetIntegerv (pname, data); }); }
	inline void GetProgramiv (GLuint program, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetProgramiv (program, pname, params); return; } GLThread::Sync ("GetProgramiv", [=] { ::glGetProgramiv (program, pname, params); }); }
	inline void GetProgramInfoLog (GLuint program, GLsizei bufSize, GLsizei *length, GLchar *infoLog) { if (!GLThread::active) { ::glGetProgramInfoLog (program, bufSize, length, infoLog); return; } GLThread::Sync ("GetProgramInfoLog", [=] { ::glGetProgramInfoLog (program, bufSize, length, infoLog); }); }
	inline void GetRenderbufferParameteriv (GLenum target, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetRenderbufferParameteriv (target, pname, params); return; } GLThread::Sync ("GetRenderbufferParameteriv", [=] { ::glGetRenderbufferParameteriv (target, pname, params); }); }
	inline void GetShaderiv (GLuint shader, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetShaderiv (shader, pname, params); return; } GLThread::Sync ("GetShaderiv", [=] { ::glGetShaderiv (shader, pname, params); }); }
	inline void GetShaderInfoLog (GLuint shader, GLsizei bufSize, GLsizei *length, GLchar *infoLog) { if (!GLThread::active) { ::glGetShaderInfoLog (shader, bufSize, length, infoLog); return; } GLThread::Sync ("GetShaderInfoLog", [=] { ::glGetShaderInfoLog (shader, bufSize, length, infoLog); }); }
	inline void GetShaderPrecisionFormat (GLenum shadertype, GLenum precisiontype, GLint *range, GLint *precision) { if (!GLThread::active) { ::glGetShaderPrecisionFormat (shadertype, precisiontype, range, precision); return; } GLThread::Sync ("GetShaderPrecisionFormat", [=] { ::glGetShaderPrecisionFormat (shadertype, precisiontype, range, precision); }); }
	inline void GetShaderSource (GLuint shader, GLsizei bufSize, GLsizei *length, GLchar *source) { if (!GLThread::active) { ::glGetShaderSource (shader, bufSize, length, source); return; } GLThread::Sync ("GetShaderSource", [=] { ::glGetShaderSource (shader, bufSize, length, source); }); }
	inline const GLubyte * GetString (GLenum name) { if (!GLThread::active) return ::glGetString (name); const GLubyte * result; GLThread::Sync ("GetString", [&] { result = ::glGetString (name); }); return result; }
	inline void GetTexParameterfv (GLenum target, GLenum pname, GLfloat *params) { if (!GLThread::active) { ::glGetTexParameterfv (target, pname, params); return; } GLThread::Sync ("GetTexParameterfv", [=] { ::glGetTexParameterfv (target, pname, params); }); }
	inline void GetTexParameteriv (GLenum target, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetTexParameteriv (target, pname, params); return; } GLThread::Sync ("GetTexParameteriv", [=] { ::glGetTexParameteriv (target, pname, params); }); }
	inline void GetUniformfv (GLuint program, GLint location, GLfloat *params) { if (!GLThread::active) { ::glGetUniformfv (program, location, params); return; } GLThread::Sync ("GetUniformfv", [=] { ::glGetUniformfv (program, location, params); }); }
	inline void GetUniformiv (GLuint program, GLint location, GLint *params) { if (!GLThread::active) { ::glGetUniformiv (program, location, params); return; } GLThread::Sync ("GetUniformiv", [=] { ::glGetUniformiv (program, location, params); }); }
	inline GLint GetUniformLocation (GLuint program, const GLchar *name) { if (!GLThread::active) return ::glGetUniformLocation (program, name); GLint result; GLThread::Sync ("GetUniformLocation", [&] { result = ::glGetUniformLocation (program, name); }); return result; }
	inline void GetVertexAttribfv (GLuint index, GLenum pname, GLfloat *params) { if (!GLThread::active) { ::glGetVertexAttribfv (index, pname, params); return; } GLThread::Sync ("GetVertexAttribfv", [=] { ::glGetVertexAttribfv (index, pname, params); }); }
	inline void GetVertexAttribiv (GLuint index, GLenum pname, GLint *params) { if (!GLThread::active) { ::glGetVertexAttribiv (index, pname, params); return; } GLThread::Sync ("GetVertexAttribiv", [=] { ::glGetVertexAttribiv (index, pname, params); }); }
	inline void GetVertexAttribPointerv (GLuint index, GLenum pname, void **pointer) { if (!GLThread::active) { ::glGetVertexAttribPointerv (index, pname, pointer); return; } GLThread::Sync ("GetVertexAttribPointerv", [=] { ::glGetVertexAttribPointerv (index, pname, pointer); }); }
	inline void Hint (GLenum target, GLenum mode) { if (!GLThread::active) { ::glHint (target, mode); return; } GLThread::Post ([=] { ::glHint (target, mode); }); }
	inline GLboolean IsBuffer (GLuint buffer) { if (!GLThread::active) return ::glIsBuffer (buffer); GLboolean result; GLThread::Sync ("IsBuffer", [&] { result = ::glIsBuffer (buffer); }); return result; }
	inline GLboolean IsEnabled (GLenum cap) { if (!GLThread::active) return ::glIsEnabled (cap); GLboolean result; GLThread::Sync ("IsEnabled", [&] { result = ::glIsEnabled (cap); }); return result; }
	inline GLboolean IsFramebuffer (GLuint framebuffer) { if (!GLThread::active) return ::glIsFramebuffer (framebuffer); GLboolean result; GLThread::Sync ("IsFramebuffer", [&] { result = ::glIsFramebuffer (framebuffer); }); return result; }
	inline GLboolean IsProgram (GLuint program) { if (!GLThread::active) return ::glIsProgram (program); GLboolean result; GLThread::Sync ("IsProgram", [&] { result = ::glIsProgram (program); }); return result; }
	inline GLboolean IsRenderbuffer (GLuint renderbuffer) { if (!GLThread::active) return ::glIsRenderbuffer (renderbuffer); GLboolean result; GLThread::Sync ("IsRenderbuffer", [&] { result = ::glIsRenderbuffer (renderbuffer); }); return result; }
	inline GLboolean IsShader (GLuint shader) { if (!GLThread::active) return ::glIsShader (shader); GLboolean result; GLThread::Sync ("IsShader", [&] { result = ::glIsShader (shader); }); return result; }
	inline GLboolean IsTexture (GLuint texture) { if (!GLThread::active) return ::glIsTexture (texture); GLboolean result; GLThread::Sync ("IsTexture", [&] { result = ::glIsTexture (texture); }); return result; }
	inline void LineWidth (GLfloat width) { if (!GLThread::active) { ::glLineWidth (width); return; } GLThread::Post ([=] { ::glLineWidth (width); }); }
	inline void LinkProgram (GLuint program) { if (!GLThread::active) { ::glLinkProgram (program); return; } GLThread::Post ([=] { ::glLinkProgram (program); }); }
	inline void PolygonOffset (GLfloat factor, GLfloat units) { if (!GLThread::active) { ::glPolygonOffset (factor, units); return; } GLThread::Post ([=] { ::glPolygonOffset (factor, units); }); }
	inline void ReadPixels (GLint x, GLint y, GLsizei width, GLsizei height, GLenum format, GLenum type, void *pixels) { if (!GLThread::active) { ::glReadPixels (x, y, width, height, format, type, pixels); return; } GLThread::Sync ("ReadPixels", [=] { ::glReadPixels (x, y, width, height, format, type, pixels); }); }
	inline void ReleaseShaderCompiler () { if (!GLThread::active) { ::glReleaseShaderCompiler (); return; } GLThread::Post ([=] { ::glReleaseShaderCompiler (); }); }
	inline void RenderbufferStorage (GLenum target, GLenum internalformat, GLsizei width, GLsizei height) { if (!GLThread::active) { ::glRenderbufferStorage (target, internalformat, width, height); return; } GLThread::Post ([=] { ::glRenderbufferStorage (target, internalformat, width, height); }); }
	inline void SampleCoverage (GLfloat value, GLboolean invert) { if (!GLThread::active) { ::glSampleCoverage (value, invert); return; } GLThread::Post ([=] { ::glSampleCoverage (value, invert); }); }
	inline void Scissor (GLint x, GLint y, GLsizei width, GLsizei height) { if (!GLThread::active) { ::glScissor (x, y, width, height); return; } GLThread::Post ([=] { ::glScissor (x, y, width, height); }); }
	inline void ShaderBinary (GLsizei count, const GLuint *shaders, GLenum binaryformat, const void *binary, GLsizei length) { if (!GLThread::active) { ::glShaderBinary (count, shaders, binaryformat, binary, length); return; } GLThread::Sync ("ShaderBinary", [=] { ::glShaderBinary (count, shaders, binaryformat, binary, length); }); }
	inline void ShaderSource (GLuint shader, GLsizei count, const GLchar *const*string, const GLint *length) { if (!GLThread::active) { ::glShaderSource (shader, count, string, length); return; } GLThread::Sync ("ShaderSource", [=] { ::glShaderSource (shader, count, string, length); }); }
	inline void StencilFunc (GLenum func, GLint ref, GLuint mask) { if (!GLThread::active) { ::glStencilFunc (func, ref, mask); return; } GLThread::Post ([=] { ::glStencilFunc (func, ref, mask); }); }
	inline void StencilFuncSeparate (GLenum face, GLenum func, GLint ref, GLuint mask) { if (!GLThread::active) { ::glStencilFuncSeparate (face, func, ref, mask); return; } GLThread::Post ([=] { ::glStencilFuncSeparate (face, func, ref, mask); }); }
	inline void StencilMask (GLuint mask) { if (!GLThread::active) { ::glStencilMask (mask); return; } GLThread::Post ([=] { ::glStencilMask (mask); }); }
	inline void StencilMaskSeparate (GLenum face, GLuint mask) { if (!GLThread::active) { ::glStencilMaskSeparate (face, mask); return; } GLThread::Post ([=] { ::glStencilMaskSeparate (face, mask); }); }
	inline void StencilOp (GLenum fail, GLenum zfail, GLenum zpass) { if (!GLThread::active) { ::glStencilOp (fail, zfail, zpass); return; } GLThread::Post ([=] { ::glStencilOp (fail, zfail, zpass); }); }
	inline void StencilOpSeparate (GLenum face, GLenum sfail, GLenum dpfail, GLenum dppass) { if (!GLThread::active) { ::glStencilOpSeparate (face, sfail, dpfail, dppass); return; } GLThread::Post ([=] { ::glStencilOpSeparate (face, sfail, dpfail, dppass); }); }
	inline void TexParameterf (GLenum target, GLenum pname, GLfloat param) { if (!GLThread::active) { ::glTexParameterf (target, pname, param); return; } GLThread::Post ([=] { ::glTexParameterf (target, pname, param); }); }
	inline void TexParameterfv (GLenum target, GLenum pname, const GLfloat *params) { if (!GLThread::active) { ::glTexParameterfv (target, pname, params); return; } GLThread::Sync ("TexParameterfv", [=] { ::glTexParameterfv (target, pname, params); }); }
	inline void TexParameteri (GLenum target, GLenum pname, GLint param) { if (!GLThread::active) { ::glTexParameteri (target, pname, param); return; } GLThread::Post ([=] { ::glTexParameteri (target, pname, param); }); }
	inline void TexParameteriv (GLenum target, GLenum pname, const GLint *params) { if (!GLThread::active) { ::glTexParameteriv (target, pname, params); return; } GLThread::Sync ("TexParameteriv", [=] { ::glTexParameteriv (target, pname, params); }); }
	inline void Uniform1f (GLint location, GLfloat v0) { if (!GLThread::active) { ::glUniform1f (location, v0); return; } GLThread::Post ([=] { ::glUniform1f (location, v0); }); }
	inline void Uniform1fv (GLint location, GLsizei count, const GLfloat *value) { if (!GLThread::active) { ::glUniform1fv (location, count, value); return; } GLThread::PostData (value, count * 1 * 4, [=] (const void* d) { ::glUniform1fv (location, count, (const GLfloat*)d); }); }
	inline void Uniform1i (GLint location, GLint v0) { if (!GLThread::active) { ::glUniform1i (location, v0); return; } GLThread::Post ([=] { ::glUniform1i (location, v0); }); }
	inline void Uniform1iv (GLint location, GLsizei count, const GLint *value) { if (!GLThread::active) { ::glUniform1iv (location, count, value); return; } GLThread::PostData (value, count * 1 * 4, [=] (const void* d) { ::glUniform1iv (location, count, (const GLint*)d); }); }
	inline void Uniform2f (GLint location, GLfloat v0, GLfloat v1) { if (!GLThread::active) { ::glUniform2f (location, v0, v1); return; } GLThread::Post ([=] { ::glUniform2f (location, v0, v1); }); }
	inline void Uniform2fv (GLint location, GLsizei count, const GLfloat *value) { if (!GLThread::active) { ::glUniform2fv (location, count, value); return; } GLThread::PostData (value, count * 2 * 4, [=] (const void* d) { ::glUniform2fv (location, count, (const GLfloat*)d); }); }
	inline void Uniform2i (GLint location, GLint v0, GLint v1) { if (!GLThread::active) { ::glUniform2i (location, v0, v1); return; } GLThread::Post ([=] { ::glUniform2i (location, v0, v1); }); }
	inline void Uniform2iv (GLint location, GLsizei count, const GLint *value) { if (!GLThread::active) { ::glUniform2iv (location, count, value); return; } GLThread::PostData (value, count * 2 * 4, [=] (const void* d) { ::glUniform2iv (location, count, (const GLint*)d); }); }
	inline void Uniform3f (GLint location, GLfloat v0, GLfloat v1, GLfloat v2) { if (!GLThread::active) { ::glUniform3f (location, v0, v1, v2); return; } GLThread::Post ([=] { ::glUniform3f (location, v0, v1, v2); }); }
	inline void Uniform3fv (GLint location, GLsizei count, const GLfloat *value) { if (!GLThread::active) { ::glUniform3fv (location, count, value); return; } GLThread::PostData (value, count * 3 * 4, [=] (const void* d) { ::glUniform3fv (location, count, (const GLfloat*)d); }); }
	inline void Uniform3i (GLint location, GLint v0, GLint v1, GLint v2) { if (!GLThread::active) { ::glUniform3i (location, v0, v1, v2); return; } GLThread::Post ([=] { ::glUniform3i (location, v0, v1, v2); }); }
	inline void Uniform3iv (GLint location, GLsizei count, const GLint *value) { if (!GLThread::active) { ::glUniform3iv (location, count, value); return; } GLThread::PostData (value, count * 3 * 4, [=] (const void* d) { ::glUniform3iv (location, count, (const GLint*)d); }); }
	inline void Uniform4f (GLint location, GLfloat v0, GLfloat v1, GLfloat v2, GLfloat v3) { if (!GLThread::active) { ::glUniform4f (location, v0, v1, v2, v3); return; } GLThread::Post ([=] { ::glUniform4f (location, v0, v1, v2, v3); }); }
	inline void Uniform4fv (GLint location, GLsizei count, const GLfloat *value) { if (!GLThread::active) { ::glUniform4fv (location, count, value); return; } GLThread::PostData (value, count * 4 * 4, [=] (const void* d) { ::glUniform4fv (location, count, (const GLfloat*)d); }); }
	inline void Uniform4i (GLint location, GLint v0, GLint v1, GLint v2, GLint v3) { if (!GLThread::active) { ::glUniform4i (location, v0, v1, v2, v3); return; } GLThread::Post ([=] { ::glUniform4i (location, v0, v1, v2, v3); }); }
	inline void Uniform4iv (GLint location, GLsizei count, const GLint *value) { if (!GLThread::active) { ::glUniform4iv (location, count, value); return; } GLThread::PostData (value, count * 4 * 4, [=] (const void* d) { ::glUniform4iv (location, count, (const GLint*)d); }); }
	inline void UniformMatrix2fv (GLint location, GLsizei count, GLboolean transpose, const GLfloat *value) { if (!GLThread::active) { ::glUniformMatrix2fv (location, count, transpose, value); return; } GLThread::PostData (value, count * 4 * 4, [=] (const void* d) { ::glUniformMatrix2fv (location, count, transpose, (const GLfloat*)d); }); }
	inline void UniformMatrix3fv (GLint location, GLsizei count, GLboolean transpose, const GLfloat *value) { if (!GLThread::active) { ::glUniformMatrix3fv (location, count, transpose, value); return; } GLThread::PostData (value, count * 9 * 4, [=] (const void* d) { ::glUniformMatrix3fv (location, count, transpose, (const GLfloat*)d); }); }
	inline void UniformMatrix4fv (GLint location, GLsizei count, GLboolean transpose, const GLfloat *value) { if (!GLThread::active) { ::glUniformMatrix4fv (location, count, transpose, value); return; } GLThread::PostData (value, count * 16 * 4, [=] (const void* d) { ::glUniformMatrix4fv (location, count, transpose, (const GLfloat*)d); }); }
	inline void UseProgram (GLuint program) { if (!GLThread::active) { ::glUseProgram (program); return; } GLThread::Post ([=] { ::glUseProgram (program); }); }
	inline void ValidateProgram (GLuint program) { if (!GLThread::active) { ::glValidateProgram (program); return; } GLThread::Post ([=] { ::glValidateProgram (program); }); }
	inline void VertexAttrib1f (GLuint index, GLfloat x) { if (!GLThread::active) { ::glVertexAttrib1f (index, x); return; } GLThread::Post ([=] { ::glVertexAttrib1f (index, x); }); }
	inline void VertexAttrib1fv (GLuint index, const GLfloat *v) { if (!GLThread::active) { ::glVertexAttrib1fv (index, v); return; } GLThread::PostData (v, 1 * 4, [=] (const void* d) { ::glVertexAttrib1fv (index, (const GLfloat*)d); }); }
	inline void VertexAttrib2f (GLuint index, GLfloat x, GLfloat y) { if (!GLThread::active) { ::glVertexAttrib2f (index, x, y); return; } GLThread::Post ([=] { ::glVertexAttrib2f (index, x, y); }); }
	inline void VertexAttrib2fv (GLuint index, const GLfloat *v) { if (!GLThread::active) { ::glVertexAttrib2fv (index, v); return; } GLThread::PostData (v, 2 * 4, [=] (const void* d) { ::glVertexAttrib2fv (index, (const GLfloat*)d); }); }
	inline void VertexAttrib3f (GLuint index, GLfloat x, GLfloat y, GLfloat z) { if (!GLThread::active) { ::glVertexAttrib3f (index, x, y, z); return; } GLThread::Post ([=] { ::glVertexAttrib3f (index, x, y, z); }); }
	inline void VertexAttrib3fv (GLuint index, const GLfloat *v) { if (!GLThread::active) { ::glVertexAttrib3fv (index, v); return; } GLThread::PostData (v, 3 * 4, [=] (const void* d) { ::glVertexAttrib3fv (index, (const GLfloat*)d); }); }
	inline void VertexAttrib4f (GLuint index, GLfloat x, GLfloat y, GLfloat z, GLfloat w) { if (!GLThread::active) { ::glVertexAttrib4f (index, x, y, z, w); return; } GLThread::Post ([=] { ::glVertexAttrib4f (index, x, y, z, w); }); }
	inline void VertexAttrib4fv (GLuint index, const GLfloat *v) { if (!GLThread::active) { ::glVertexAttrib4fv (index, v); return; } GLThread::PostData (v, 4 * 4, [=] (const void* d) { ::glVertexAttrib4fv (index, (const GLfloat*)d); }); }
	inline void Viewport (GLint x, GLint y, GLsizei width, GLsizei height) { if (!GLThread::active) { ::glViewport (x, y, width, height); return; } GLThread::Post ([=] { ::glViewport (x, y, width, height); }); }

} }

#define glActiveTexture lime::glt::ActiveTexture
#define glAttachShader lime::glt::AttachShader
#define glBindAttribLocation lime::glt::BindAttribLocation
#define glBindBuffer lime::glt::BindBuffer
#define glBindFramebuffer lime::glt::BindFramebuffer
#define glBindRenderbuffer lime::glt::BindRenderbuffer
#define glBindTexture lime::glt::BindTexture
#define glBlendColor lime::glt::BlendColor
#define glBlendEquation lime::glt::BlendEquation
#define glBlendEquationSeparate lime::glt::BlendEquationSeparate
#define glBlendFunc lime::glt::BlendFunc
#define glBlendFuncSeparate lime::glt::BlendFuncSeparate
#define glBufferData lime::glt::BufferData
#define glBufferSubData lime::glt::BufferSubData
#define glCheckFramebufferStatus lime::glt::CheckFramebufferStatus
#define glClear lime::glt::Clear
#define glClearColor lime::glt::ClearColor
#define glClearDepthf lime::glt::ClearDepthf
#define glClearStencil lime::glt::ClearStencil
#define glColorMask lime::glt::ColorMask
#define glCompileShader lime::glt::CompileShader
#define glCompressedTexImage2D lime::glt::CompressedTexImage2D
#define glCompressedTexSubImage2D lime::glt::CompressedTexSubImage2D
#define glCopyTexImage2D lime::glt::CopyTexImage2D
#define glCopyTexSubImage2D lime::glt::CopyTexSubImage2D
#define glCreateProgram lime::glt::CreateProgram
#define glCreateShader lime::glt::CreateShader
#define glCullFace lime::glt::CullFace
#define glDeleteBuffers lime::glt::DeleteBuffers
#define glDeleteFramebuffers lime::glt::DeleteFramebuffers
#define glDeleteProgram lime::glt::DeleteProgram
#define glDeleteRenderbuffers lime::glt::DeleteRenderbuffers
#define glDeleteShader lime::glt::DeleteShader
#define glDeleteTextures lime::glt::DeleteTextures
#define glDepthFunc lime::glt::DepthFunc
#define glDepthMask lime::glt::DepthMask
#define glDepthRangef lime::glt::DepthRangef
#define glDetachShader lime::glt::DetachShader
#define glDisable lime::glt::Disable
#define glDisableVertexAttribArray lime::glt::DisableVertexAttribArray
#define glDrawArrays lime::glt::DrawArrays
#define glDrawElements lime::glt::DrawElements
#define glEnable lime::glt::Enable
#define glEnableVertexAttribArray lime::glt::EnableVertexAttribArray
#define glFinish lime::glt::Finish
#define glFlush lime::glt::Flush
#define glFramebufferRenderbuffer lime::glt::FramebufferRenderbuffer
#define glFramebufferTexture2D lime::glt::FramebufferTexture2D
#define glFrontFace lime::glt::FrontFace
#define glGenBuffers lime::glt::GenBuffers
#define glGenerateMipmap lime::glt::GenerateMipmap
#define glGenFramebuffers lime::glt::GenFramebuffers
#define glGenRenderbuffers lime::glt::GenRenderbuffers
#define glGenTextures lime::glt::GenTextures
#define glGetActiveAttrib lime::glt::GetActiveAttrib
#define glGetActiveUniform lime::glt::GetActiveUniform
#define glGetAttachedShaders lime::glt::GetAttachedShaders
#define glGetAttribLocation lime::glt::GetAttribLocation
#define glGetBooleanv lime::glt::GetBooleanv
#define glGetBufferParameteriv lime::glt::GetBufferParameteriv
#define glGetError lime::glt::GetError
#define glGetFloatv lime::glt::GetFloatv
#define glGetFramebufferAttachmentParameteriv lime::glt::GetFramebufferAttachmentParameteriv
#define glGetIntegerv lime::glt::GetIntegerv
#define glGetProgramiv lime::glt::GetProgramiv
#define glGetProgramInfoLog lime::glt::GetProgramInfoLog
#define glGetRenderbufferParameteriv lime::glt::GetRenderbufferParameteriv
#define glGetShaderiv lime::glt::GetShaderiv
#define glGetShaderInfoLog lime::glt::GetShaderInfoLog
#define glGetShaderPrecisionFormat lime::glt::GetShaderPrecisionFormat
#define glGetShaderSource lime::glt::GetShaderSource
#define glGetString lime::glt::GetString
#define glGetTexParameterfv lime::glt::GetTexParameterfv
#define glGetTexParameteriv lime::glt::GetTexParameteriv
#define glGetUniformfv lime::glt::GetUniformfv
#define glGetUniformiv lime::glt::GetUniformiv
#define glGetUniformLocation lime::glt::GetUniformLocation
#define glGetVertexAttribfv lime::glt::GetVertexAttribfv
#define glGetVertexAttribiv lime::glt::GetVertexAttribiv
#define glGetVertexAttribPointerv lime::glt::GetVertexAttribPointerv
#define glHint lime::glt::Hint
#define glIsBuffer lime::glt::IsBuffer
#define glIsEnabled lime::glt::IsEnabled
#define glIsFramebuffer lime::glt::IsFramebuffer
#define glIsProgram lime::glt::IsProgram
#define glIsRenderbuffer lime::glt::IsRenderbuffer
#define glIsShader lime::glt::IsShader
#define glIsTexture lime::glt::IsTexture
#define glLineWidth lime::glt::LineWidth
#define glLinkProgram lime::glt::LinkProgram
#define glPixelStorei lime::glt::PixelStorei
#define glPolygonOffset lime::glt::PolygonOffset
#define glReadPixels lime::glt::ReadPixels
#define glReleaseShaderCompiler lime::glt::ReleaseShaderCompiler
#define glRenderbufferStorage lime::glt::RenderbufferStorage
#define glSampleCoverage lime::glt::SampleCoverage
#define glScissor lime::glt::Scissor
#define glShaderBinary lime::glt::ShaderBinary
#define glShaderSource lime::glt::ShaderSource
#define glStencilFunc lime::glt::StencilFunc
#define glStencilFuncSeparate lime::glt::StencilFuncSeparate
#define glStencilMask lime::glt::StencilMask
#define glStencilMaskSeparate lime::glt::StencilMaskSeparate
#define glStencilOp lime::glt::StencilOp
#define glStencilOpSeparate lime::glt::StencilOpSeparate
#define glTexImage2D lime::glt::TexImage2D
#define glTexParameterf lime::glt::TexParameterf
#define glTexParameterfv lime::glt::TexParameterfv
#define glTexParameteri lime::glt::TexParameteri
#define glTexParameteriv lime::glt::TexParameteriv
#define glTexSubImage2D lime::glt::TexSubImage2D
#define glUniform1f lime::glt::Uniform1f
#define glUniform1fv lime::glt::Uniform1fv
#define glUniform1i lime::glt::Uniform1i
#define glUniform1iv lime::glt::Uniform1iv
#define glUniform2f lime::glt::Uniform2f
#define glUniform2fv lime::glt::Uniform2fv
#define glUniform2i lime::glt::Uniform2i
#define glUniform2iv lime::glt::Uniform2iv
#define glUniform3f lime::glt::Uniform3f
#define glUniform3fv lime::glt::Uniform3fv
#define glUniform3i lime::glt::Uniform3i
#define glUniform3iv lime::glt::Uniform3iv
#define glUniform4f lime::glt::Uniform4f
#define glUniform4fv lime::glt::Uniform4fv
#define glUniform4i lime::glt::Uniform4i
#define glUniform4iv lime::glt::Uniform4iv
#define glUniformMatrix2fv lime::glt::UniformMatrix2fv
#define glUniformMatrix3fv lime::glt::UniformMatrix3fv
#define glUniformMatrix4fv lime::glt::UniformMatrix4fv
#define glUseProgram lime::glt::UseProgram
#define glValidateProgram lime::glt::ValidateProgram
#define glVertexAttrib1f lime::glt::VertexAttrib1f
#define glVertexAttrib1fv lime::glt::VertexAttrib1fv
#define glVertexAttrib2f lime::glt::VertexAttrib2f
#define glVertexAttrib2fv lime::glt::VertexAttrib2fv
#define glVertexAttrib3f lime::glt::VertexAttrib3f
#define glVertexAttrib3fv lime::glt::VertexAttrib3fv
#define glVertexAttrib4f lime::glt::VertexAttrib4f
#define glVertexAttrib4fv lime::glt::VertexAttrib4fv
#define glVertexAttribPointer lime::glt::VertexAttribPointer
#define glViewport lime::glt::Viewport

#endif

#endif
