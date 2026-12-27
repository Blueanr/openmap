FROM node:24-alpine
WORKDIR /app
COPY --chown=node:node index.mjs providers.mjs ./
ENV OPENMAP_HOST=0.0.0.0 PORT=8787
EXPOSE 8787
USER node
CMD ["node", "index.mjs"]
