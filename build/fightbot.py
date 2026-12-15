# Holds attack (J) and walks in a square through the uinput bridge, for FPS tests.
import socket, sys, time
secs = float(sys.argv[1]) if len(sys.argv) > 1 else 60
s = socket.create_connection(("127.0.0.1", 5599))
def k(code, v): s.sendall(("K %d %d\n" % (code, v)).encode())
J, W, A, S, D = 36, 17, 30, 31, 32
k(J, 1)
end = time.time() + secs
dirs = [D, S, A, W]
i = 0
while time.time() < end:
    d = dirs[i % 4]
    k(d, 1); time.sleep(1.5); k(d, 0)
    i += 1
k(J, 0)
s.close()
