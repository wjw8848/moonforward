FROM gcc:14-bookworm

COPY integration/check_moonc.py /tmp/check_moonc.py
RUN curl -fsSL --retry 2 https://cli.moonbitlang.com/install/unix.sh -o /tmp/moon-install.sh \
    && bash /tmp/moon-install.sh \
    && rm /tmp/moon-install.sh
ENV PATH="/root/.moon/bin:${PATH}"

# async 0.22.4 uses a glibc extension in its thread-pool stub.
RUN printf '%s\n' '#!/bin/sh' 'for arg do' \
    '  case "$arg" in */.mooncakes/*/thread_pool.c) exec /usr/bin/cc -D_GNU_SOURCE "$@";; esac' \
    'done' 'exec /usr/bin/cc "$@"' > /usr/local/bin/cc \
    && chmod +x /usr/local/bin/cc \
    && ln -s /usr/bin/ar /usr/local/bin/ar

RUN python3 /tmp/check_moonc.py

WORKDIR /work
COPY moon.mod ./
# Keep registry metadata cached across source edits. Limit retries on cold builds.
RUN for attempt in 1 2 3; do \
      if moon update; then exit 0; fi; \
      if [ "$attempt" -lt 3 ]; then sleep 2; fi; \
    done; exit 1
COPY moon.pkg *.mbt ./
COPY tcp/ tcp/
COPY cmd/demo/ cmd/demo/
COPY cmd/moonforward/ cmd/moonforward/
RUN moon check --target native --deny-warn && moon test --target native \
    && moon build --target native cmd/demo cmd/moonforward
ENTRYPOINT ["moon", "run", "cmd/demo", "--target", "native", "--"]
