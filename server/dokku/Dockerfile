FROM dokku/dokku:0.38.34
# Part of the image, not a mount: without these rules GitHub's key could run any Dokku command,
# and through Docker that means the whole server.
COPY --chown=dokku:dokku previews /var/lib/dokku/plugins/available/previews
RUN ln -s /var/lib/dokku/plugins/available/previews /var/lib/dokku/plugins/enabled/previews
COPY docker-socket.sh /etc/my_init.d/05_docker_socket
COPY removed/nginx.conf /etc/nginx/conf.d/removed-preview.conf
COPY removed/index.html /var/www/removed-preview/index.html
