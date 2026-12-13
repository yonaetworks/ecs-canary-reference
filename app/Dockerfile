# Tiny demo app: answers its version on "/" and 200 on "/health".
# Build with --build-arg BROKEN=true to get a revision that returns 500 on "/"
# while staying healthy, so a reviewer has to catch it in the dark review.
FROM public.ecr.aws/nginx/nginx:stable-alpine

ARG VERSION=dev
ARG BROKEN=false

RUN set -eu; \
    if [ "$BROKEN" = "true" ]; then root='return 500 "{\"version\":\"'"$VERSION"'\",\"error\":\"broken on purpose\"}\n";'; \
    else root='return 200 "{\"version\":\"'"$VERSION"'\"}\n";'; fi; \
    printf '%s\n' \
      'server {' \
      '  listen 80;' \
      '  default_type application/json;' \
      '  location = /health { return 200 "ok\n"; }' \
      "  location / { $root }" \
      '}' > /etc/nginx/conf.d/default.conf; \
    nginx -t
