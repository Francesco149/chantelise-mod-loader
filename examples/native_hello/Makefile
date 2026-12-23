# examples/native_hello/Makefile — build native_hello.dll (a native CmlModInit mod).
#
#   nix develop --command make -C examples/native_hello
#
# -static-libgcc: no libgcc_s in the game's search path.  -I../../core finds cml_mod_api.h (an
# out-of-tree mod copies that one header beside its source).  CmlModInit is __cdecl: exported undecorated.

CC := i686-w64-mingw32-gcc

all: native_hello.dll

native_hello.dll: native_hello.c ../../core/cml_mod_api.h
	$(CC) -O2 -Wall -Wextra -shared -static -static-libgcc -I../../core -o $@ native_hello.c -lkernel32
	@echo "  built $@  (drop it in the game's mods\\ folder)"

clean:
	rm -f native_hello.dll
