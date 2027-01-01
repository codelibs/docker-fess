FROM ghcr.io/codelibs/fess:15.10.0

# Tesseract language data to install, as space-separated traineddata names, such as "eng chi_sim".
# Each becomes the Alpine package tesseract-ocr-data-<name>.
ARG TESSERACT_LANGS="eng jpn"

RUN apk add --no-cache tesseract-ocr tesseract-ocr-data-osd \
    $(printf 'tesseract-ocr-data-%s ' $TESSERACT_LANGS)
