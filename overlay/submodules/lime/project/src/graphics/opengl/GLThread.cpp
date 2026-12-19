#include "OpenGL.h"
#include "GLThreadCalls.h"

#ifdef LIME_GL_THREAD

#include <SDL.h>
#include <android/log.h>
#include <atomic>
#include <condition_variable>
#include <map>
#include <mutex>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <sys/resource.h>
#include <thread>
#include <time.h>


namespace lime {


	bool GLThread::active = false;

	glt::State glt::state;

	struct Header {

		void (*run) (void*);
		uint32_t size;
		uint32_t pad;

	};

	static const size_t RING = 4 * 1024 * 1024;
	// Written calls are handed over in parts of this size, so the thread isn't woken for each
	static const size_t PART = 8 * 1024;
	// Data kept outside the ring, at most
	static const size_t MAX_APART = 48 * 1024 * 1024;

	static char* ring = NULL;
	// Positions only grow; the place in the ring is their remainder
	static uint64_t head = 0;
	static uint64_t handed = 0;
	static std::atomic<uint64_t> writePos (0);
	static std::atomic<uint64_t> readPos (0);
	static std::atomic<bool> sleeping (false);
	static std::atomic<uint64_t> waitedFor (UINT64_MAX);
	static std::atomic<size_t> apartBytes (0);
	// Never destroyed: the thread still waits on them as the process ends
	static std::mutex& mutex = *new std::mutex ();
	static std::condition_variable& workCondition = *new std::condition_variable ();
	static std::condition_variable& doneCondition = *new std::condition_variable ();

	static std::atomic<int> holds (0);
	static bool background = false;
	static bool failed = false;
	static bool watching = false;
	static bool debug = false;
	static int enabled = -1;
	static int flips = 0;
	// Where the last frames shown end, and how many of them may still be waiting
	static uint64_t lastFlips[4] = { 0 };
	static int depth = 1;
	static int flipIndex = 0;
	static SDL_Window* glWindow = NULL;
	static void* glContext = NULL;
	static SDL_threadID owner = 0;

	// For "debug": the calls waited for, with the time, in microseconds
	struct Waited { int count; double time; double longest; };
	static std::map<std::string, Waited> waits;
	static int debugFlips = 0;
	static double lastFlipTime = 0;
	static std::atomic<int64_t> swapTime (0);
	static std::atomic<int64_t> idleTime (0);


	static double now () {

		struct timespec time;
		clock_gettime (CLOCK_MONOTONIC, &time);
		return time.tv_sec * 1e6 + time.tv_nsec / 1e3;

	}


	static void note (const char* name, double time) {

		Waited& waited = waits[name];
		waited.count++;
		waited.time += time;
		if (time > waited.longest) waited.longest = time;

	}


	static inline void relax () {

		#if defined (__aarch64__) || defined (__arm__)
		__asm__ __volatile__ ("yield");
		#endif

	}


	static void threadLoop () {

		pthread_setname_np (pthread_self (), "GLThread");
		setpriority (PRIO_PROCESS, 0, -8);
		uint64_t position = 0;

		while (true) {

			uint64_t end = writePos.load (std::memory_order_acquire);

			if (position == end) {

				double from = debug ? now () : 0;

				// Looks for work a little longer than the gap between two hand-overs of one frame: waking
				// this thread costs the game's thread a system call each time
				double until = now () + 60;

				do {

					for (int i = 0; i < 64 && position == end; i++) {

						relax ();
						end = writePos.load (std::memory_order_acquire);

					}

				} while (position == end && now () < until);

				if (position == end) {

					std::unique_lock<std::mutex> lock (mutex);
					sleeping.store (true);
					while ((end = writePos.load ()) == position) workCondition.wait (lock);
					sleeping.store (false);

				}

				if (debug) idleTime.fetch_add ((int64_t)(now () - from));

			}

			while (position != end) {

				Header* header = (Header*)(ring + position % RING);
				if (header->run) header->run (header + 1);
				position += header->size;
				readPos.store (position);

				if (position >= waitedFor.load ()) {

					std::lock_guard<std::mutex> lock (mutex);
					doneCondition.notify_one ();

				}

			}

		}

	}


	static void hand () {

		if (handed == head) return;
		handed = head;
		writePos.store (head);

		if (sleeping.load ()) {

			std::lock_guard<std::mutex> lock (mutex);
			workCondition.notify_one ();

		}

	}


	static void waitRead (uint64_t position) {

		if (readPos.load (std::memory_order_acquire) >= position) return;
		hand ();

		for (int i = 0; i < 2000; i++) {

			if (readPos.load (std::memory_order_acquire) >= position) return;
			relax ();

		}

		std::unique_lock<std::mutex> lock (mutex);
		waitedFor.store (position);
		while (readPos.load () < position) doneCondition.wait (lock);
		waitedFor.store (UINT64_MAX);

	}


	void* GLThread::Alloc (void (*run) (void*), size_t size) {

		size_t total = (sizeof (Header) + size + 15) & ~(size_t)15;
		size_t left = RING - head % RING;

		if (left < total) {

			// A call isn't split over the end of the ring
			if (debug && head + left > RING + readPos.load ()) note ("(ring full)", 0);
			if (head + left > RING) waitRead (head + left - RING);
			Header* skip = (Header*)(ring + head % RING);
			skip->run = NULL;
			skip->size = (uint32_t)left;
			head += left;

		}

		if (head + total > RING) waitRead (head + total - RING);
		Header* header = (Header*)(ring + head % RING);
		header->run = run;
		header->size = (uint32_t)total;
		head += total;
		return header + 1;

	}


	void GLThread::Written () {

		if (head - handed >= PART) hand ();

	}


	void* GLThread::AllocApart (size_t size) {

		if (apartBytes.load () + size > MAX_APART) waitRead (head);
		apartBytes.fetch_add (size);
		void* data = malloc (size);
		if (!data) abort ();
		return data;

	}


	void GLThread::FreeApart (void* data, size_t size) {

		free (data);
		apartBytes.fetch_sub (size);

	}


	void GLThread::Wait (const char* name) {

		double from = debug ? now () : 0;
		waitRead (head);
		if (debug && name) note (name, now () - from);

	}


	// A phone whose graphics driver does not bear the thread: the starts that ended before the thread had shown
	// SAFE_FRAMES frames are counted in a file, and after two of them in a row the game runs without the thread.
	static const int SAFE_FRAMES = 600;
	static int trial = 0;
	static std::string trialPath;


	static void beginTrial () {

		if (trial != 0 || trialPath.empty ()) return;
		trial = 1;
		int count = 0;
		FILE* file = fopen (trialPath.c_str (), "r");
		if (file) { if (fscanf (file, "%d", &count) != 1) count = 0; fclose (file); }
		file = fopen (trialPath.c_str (), "w");
		if (file) { fprintf (file, "%d", count + 1); fclose (file); }

	}


	static void trialFrame () {

		if (trial <= 0 || ++trial <= SAFE_FRAMES) return;
		trial = -1;
		remove (trialPath.c_str ());

	}


	static int SDLCALL watchEvents (void*, SDL_Event* event) {

		if (SDL_ThreadID () != owner) return 1;

		if (event->type == SDL_APP_WILLENTERBACKGROUND) {

			// SDL puts the context aside on the application's thread next
			background = true;
			// Shown for a while and left by the player: not a crash
			if (trial > 120) trial = SAFE_FRAMES;
			trialFrame ();
			GLThread::Acquire ();

		} else if (event->type == SDL_APP_DIDENTERFOREGROUND) {

			background = false;

		}

		return 1;

	}


	static bool start (SDL_Window* window, void* context) {

		if (enabled < 0) {

			enabled = std::thread::hardware_concurrency () > 2 ? 1 : 0;
			const char* path = SDL_AndroidGetInternalStoragePath ();
			FILE* file = path ? fopen ((std::string (path) + "/gl-thread.txt").c_str (), "r") : NULL;

			if (file) {

				char text[32] = { 0 };
				if (fread (text, 1, sizeof (text) - 1, file) > 0) {

					if (text[0] == '0') enabled = 0;
					debug = strstr (text, "debug") != NULL;
					const char* wanted = strstr (text, "depth=");
					if (wanted && wanted[6] >= '1' && wanted[6] <= '3') depth = wanted[6] - '0';

				}
				fclose (file);

			}

			if (path) {

				trialPath = std::string (path) + "/gl-thread-trial.txt";
				file = fopen (trialPath.c_str (), "r");

				if (file) {

					int count = 0;
					if (fscanf (file, "%d", &count) == 1 && count >= 2) enabled = 0;
					fclose (file);
					if (!enabled) __android_log_print (ANDROID_LOG_INFO, "GLThread", "off: the last %d starts with it ended early", count);

				}

			}

			__android_log_print (ANDROID_LOG_INFO, "GLThread", "%s", enabled ? "on" : "off");

		}

		if (!enabled || failed || background || holds.load () > 0 || ++flips < 3 || SDL_GL_GetCurrentContext () != context) return false;

		if (!ring) {

			if (posix_memalign ((void**)&ring, 64, RING) != 0) {

				ring = NULL;

				failed = true;
				return false;

			}
			std::thread (threadLoop).detach ();

		}

		owner = SDL_ThreadID ();
		if (!watching) {

			watching = true;
			SDL_AddEventWatch (watchEvents, NULL);

		}

		beginTrial ();
		if (SDL_GL_MakeCurrent (window, NULL) != 0) return false;

		bool current = false;
		GLThread::Sync (NULL, [&] { current = SDL_GL_MakeCurrent (window, context) == 0; });

		if (!current) {

			__android_log_print (ANDROID_LOG_INFO, "GLThread", "the thread could not take the context: %s", SDL_GetError ());
			failed = true;
			SDL_GL_MakeCurrent (window, context);
			return false;

		}

		glWindow = window;
		glContext = context;
		for (int i = 0; i < 4; i++) lastFlips[i] = head;
		GLThread::active = true;
		return true;

	}


	void GLThread::Flip (SDL_Window* window, void* context) {

		if (!active || window != glWindow || context != glContext) {

			Acquire ();
			SDL_GL_SwapWindow (window);
			start (window, context);
			return;

		}

		Post ([window] {

			double from = debug ? now () : 0;
			SDL_GL_SwapWindow (window);
			if (debug) swapTime.fetch_add ((int64_t)(now () - from));

		});
		hand ();
		trialFrame ();
		// A frame may wait to be shown while the next is made
		double from = debug ? now () : 0;
		waitRead (lastFlips[(flipIndex + 4 - depth) % 4]);
		if (debug) note ("(frame before)", now () - from);
		lastFlips[flipIndex] = head;
		flipIndex = (flipIndex + 1) % 4;

		if (debug) {

			// The exact time of each slow frame, on simpleperf's clock, to line a profile up with
			static double last = 0;
			double time = now ();
			if (last && time - last > 14000) __android_log_print (ANDROID_LOG_INFO, "GLThread", "slow frame %.1f ms from %.3f, waited %.1f", (time - last) / 1e3, last / 1e6, (time - from) / 1e3);
			last = time;

		}

		if (debug && ++debugFlips >= 600) {

			debugFlips = 0;
			double time = now ();
			char text[200];
			std::string all;
			for (std::map<std::string, Waited>::iterator i = waits.begin (); i != waits.end (); ++i) {

				snprintf (text, sizeof (text), " %s %d times %.1f ms, longest %.1f;", i->first.c_str (), i->second.count, i->second.time / 1e3, i->second.longest / 1e3);
				all += text;

			}
			__android_log_print (ANDROID_LOG_INFO, "GLThread", "600 frames in %.0f ms, thread idle %.0f, swaps %.0f, waits:%s", (time - lastFlipTime) / 1e3, idleTime.exchange (0) / 1e3, swapTime.exchange (0) / 1e3, all.c_str ());
			lastFlipTime = time;
			waits.clear ();

		}

	}


	void GLThread::Acquire () {

		if (!active) return;
		SDL_Window* window = glWindow;
		Sync (NULL, [window] { SDL_GL_MakeCurrent (window, NULL); });
		active = false;
		flips = 0;
		SDL_GL_MakeCurrent (window, glContext);

	}


	void GLThread::Hold () {

		holds.fetch_add (1);
		Acquire ();

	}


	void GLThread::Unhold () {

		holds.fetch_sub (1);

	}


	void* GLThread::Context () {

		return active ? glContext : SDL_GL_GetCurrentContext ();

	}


}

#endif
