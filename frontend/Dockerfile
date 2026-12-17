# ---- Etape 1 : build Angular ----
FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build -- --configuration production

# ---- Etape 2 : serveur nginx ----
FROM nginx:alpine
ENV NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 \
    BACKEND_HOST=backend
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist/frontend/browser /usr/share/nginx/html
EXPOSE 80
