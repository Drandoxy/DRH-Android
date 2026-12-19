#ifndef LIME_GRAPHICS_OPENGL_GL_THREAD_H
#define LIME_GRAPHICS_OPENGL_GL_THREAD_H

// Android: a thread that runs the OpenGL calls and shows the frames, while the
// application's thread goes on with the next frame. Calls are written to a ring
// buffer, with a copy of the data they point to. A call with a result waits for
// the thread to reach it. The context goes back to the application's thread
// (Acquire) while the application is in the background, while a video is decoded,
// and for anything else that needs it there, and returns to the GL thread with a
// later frame. files/gl-thread.txt holding "0" turns all of it off, "debug" logs
// the calls waited for.

#if defined (ANDROID) && defined (LIME_SDL)
#define LIME_GL_THREAD

#include <new>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

struct SDL_Window;

namespace lime {

	class GLThread {

		public:

			// Whether calls go to the thread; only read and written by the application's thread
			static bool active;

			// Shows the frame: on the thread when it runs, else right here. Starts the thread when it can.
			static void Flip (SDL_Window* window, void* context);

			// Waits for every call so far and takes the context back
			static void Acquire ();

			// Keeps the context on the application's thread until as many calls of Unhold
			static void Hold ();
			static void Unhold ();

			// The context current for the application, on whichever thread it is
			static void* Context ();

			template <typename F> static void Post (const F& f) {

				new (Alloc (&Call<F>, sizeof (F))) F (f);
				Written ();

			}

			// f is called with a copy of the data, or NULL for NULL
			template <typename F> static void PostData (const void* data, size_t size, const F& f) {

				typedef DataCall<F> Record;
				bool apart = size > MAX_INLINE;
				size_t start = (sizeof (Record) + 15) & ~(size_t)15;
				void* copy = apart ? AllocApart (size) : NULL;
				char* place = (char*)Alloc (&Record::Run, start + (data && !apart ? size : 0));
				if (data && !apart) copy = place + start;
				if (data) memcpy (copy, data, size);
				new (place) Record (f, data ? copy : NULL, apart ? copy : NULL, size);
				Written ();

			}

			// Runs f on the thread and waits for it
			template <typename F> static void Sync (const char* name, const F& f) {

				const F* pointer = &f;
				Post ([pointer] { (*pointer) (); });
				Wait (name);

			}

		private:

			enum { MAX_INLINE = 64 * 1024 };

			template <typename F> static void Call (void* place) { (*(F*)place) (); }

			template <typename F> struct DataCall {

				F f;
				const void* data;
				void* apart;
				size_t size;

				DataCall (const F& f, const void* data, void* apart, size_t size) : f (f), data (data), apart (apart), size (size) {}

				static void Run (void* place) {

					DataCall* call = (DataCall*)place;
					call->f (call->data);
					if (call->apart) FreeApart (call->apart, call->size);

				}

			};

			static void* Alloc (void (*run) (void*), size_t size);
			static void* AllocApart (size_t size);
			static void FreeApart (void* data, size_t size);
			static void Written ();
			static void Wait (const char* name);

	};

}

#endif

#endif
