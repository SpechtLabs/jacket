# libgpod, the established open implementation, as a second opinion on the databases. For tests only; nothing of it is part of jacket.
FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends gcc libc6-dev pkg-config libgpod-dev >/dev/null && rm -rf /var/lib/apt/lists/*
COPY reference.c /src/
RUN gcc -Wall -Werror=implicit-function-declaration /src/reference.c -o /usr/local/bin/reference $(pkg-config --cflags --libs libgpod-1.0 gdk-pixbuf-2.0)
ENTRYPOINT ["reference"]
