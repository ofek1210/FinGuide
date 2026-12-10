# bookworm: Debian 11 (bullseye) is EOL and its security mirror 404s on apt-get
FROM node:20-bookworm

# Install system dependencies for OCR
RUN apt-get update && apt-get install -y --no-install-recommends \
    tesseract-ocr \
    tesseract-ocr-heb \
    poppler-utils \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/app

# Monorepo layout — backend depends on "finguide-monorepo": "file:.."
# Lockfiles are gitignored, so copy them only when present (globs)
COPY package*.json ./
COPY backend/package*.json ./backend/
RUN npm install --prefix backend

WORKDIR /usr/src/app/backend
COPY backend/ .

ENV NODE_ENV=development
ENV PORT=5000

EXPOSE 5000

CMD ["npm", "run", "dev"]
