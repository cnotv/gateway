# The before and after page. Browsers cannot read TypeScript.
FROM node:24-alpine AS compare
COPY compare /compare
RUN cd /compare && npx --yes esbuild@0.25.12 compare.ts worker.ts --bundle --minify --format=esm --outdir=/page \
  && cp index.html compare.css /page

FROM dokku/dokku:0.38.34
# Part of the image, not a mount: without these rules GitHub's key could run any Dokku command,
# and through Docker that means the whole server.
COPY --chown=dokku:dokku previews /var/lib/dokku/plugins/available/previews
RUN ln -s /var/lib/dokku/plugins/available/previews /var/lib/dokku/plugins/enabled/previews
COPY --from=compare /page /usr/share/preview-compare
COPY docker-socket.sh /etc/my_init.d/05_docker_socket
COPY removed/nginx.conf /etc/nginx/conf.d/removed-preview.conf
COPY removed/index.html /var/www/removed-preview/index.html
