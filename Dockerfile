# Production image: backend API + built frontend SPA served from the same origin.
# Dev image (nodemon, NODE_ENV=development) stays in backend/Dockerfile.
#
#   docker build --build-arg VITE_GOOGLE_CLIENT_ID=<client-id> -t finguide .
#   docker run -p 8080:8080 --env-file backend/.env finguide

# ---------- Stage 1: build the frontend ----------
FROM node:20-bullseye-slim AS frontend-build

WORKDIR /app
# Monorepo layout — frontend depends on "finguide-monorepo": "file:.."
COPY package.json package-lock.json ./
COPY frontend/package.json frontend/package-lock.json ./frontend/
RUN npm ci --prefix frontend

COPY frontend/ ./frontend/

# Vite inlines VITE_* at build time, so the Google client id is a build arg
ARG VITE_GOOGLE_CLIENT_ID
ENV VITE_GOOGLE_CLIENT_ID=${VITE_GOOGLE_CLIENT_ID}
RUN npm run build --prefix frontend

# ---------- Stage 2: runtime ----------
# bullseye matches backend/Dockerfile so tesseract behaves the same as in dev
FROM node:20-bullseye-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    tesseract-ocr \
    tesseract-ocr-heb \
    poppler-utils \
    ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/app
COPY package.json package-lock.json ./
COPY backend/package.json backend/package-lock.json ./backend/
RUN npm ci --omit=dev --prefix backend && npm cache clean --force

WORKDIR /usr/src/app/backend
COPY backend/ .
COPY --from=frontend-build /app/frontend/dist ./public

RUN mkdir -p uploads/profile-images .work

ENV NODE_ENV=production \
    PORT=8080 \
    FRONTEND_DIST_DIR=/usr/src/app/backend/public

# Runs as root on purpose: uploads/ is mounted from Azure Files (SMB) in
# production, and those mounts are root-owned.
EXPOSE 8080

CMD ["node", "server.js"]
