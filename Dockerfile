# Production image: backend API + built frontend SPA served from the same origin.
# Dev image (nodemon, NODE_ENV=development) stays in backend/Dockerfile.
#
#   docker build --build-arg VITE_GOOGLE_CLIENT_ID=<client-id> -t finguide .
#   docker run -p 8080:8080 --env-file backend/.env finguide

# ---------- Stage 1: build the frontend ----------
FROM node:20-bookworm-slim AS frontend-build

WORKDIR /app
# Monorepo layout — frontend depends on "finguide-monorepo": "file:.."
# package-lock.json files are gitignored in this repo, so a clean checkout has
# none: the globs copy them only when present, and npm ci needs one.
COPY package*.json ./
COPY frontend/package*.json ./frontend/
RUN if [ -f frontend/package-lock.json ]; then npm ci --prefix frontend; \
    else npm install --prefix frontend --no-audit --no-fund; fi

COPY frontend/ ./frontend/

# Vite inlines VITE_* at build time, so the Google client id is a build arg
ARG VITE_GOOGLE_CLIENT_ID
ENV VITE_GOOGLE_CLIENT_ID=${VITE_GOOGLE_CLIENT_ID}
RUN npm run build --prefix frontend

# ---------- Stage 2: runtime ----------
# bookworm, not bullseye: Debian 11 is EOL and its security mirror now 404s,
# so apt-get fails. Note bookworm ships tesseract 5 (bullseye had 4.1).
FROM node:20-bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    tesseract-ocr \
    tesseract-ocr-heb \
    poppler-utils \
    ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/app
COPY package*.json ./
COPY backend/package*.json ./backend/
RUN if [ -f backend/package-lock.json ]; then npm ci --omit=dev --prefix backend; \
    else npm install --omit=dev --prefix backend --no-audit --no-fund; fi \
  && npm cache clean --force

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
