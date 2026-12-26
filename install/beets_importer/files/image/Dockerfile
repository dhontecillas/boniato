# Image of the beets_importer service: beets with its plugins and importer.py.
# Built on your computer by install/beets_importer/build.sh. No Node, no npm.
FROM python:3-alpine
# To upgrade beets, change this and run build.sh, then install.sh.
ARG BEETS_VERSION=2.15.0
# chromaprint: fpcalc, for the chroma (AcoustID) plugin. tzdata: TZ in logs.
RUN apk add --no-cache chromaprint tzdata \
 && pip install --no-cache-dir --root-user-action=ignore \
        "beets[chroma,fetchart,embedart,lastgenre]==${BEETS_VERSION}" \
 && beet version
COPY importer.py /usr/local/bin/importer
RUN chmod 755 /usr/local/bin/importer
ENV BEETSDIR=/config PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
ENTRYPOINT ["importer"]
