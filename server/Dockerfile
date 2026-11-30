FROM node:22-alpine
WORKDIR /app
COPY beamx-signal.mjs .
# The data volume must be writable by the unprivileged user, otherwise
# saving device registrations fails.
RUN mkdir -p /data && chown node:node /data
USER node
ENV PORT=8080 DATA_DIR=/data
EXPOSE 8080
CMD ["node", "beamx-signal.mjs"]
