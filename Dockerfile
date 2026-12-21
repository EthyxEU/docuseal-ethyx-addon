# ETHYX DocuSeal image: the official free edition plus the ETHYX PDF add-on.
# No DocuSeal file is changed; the two add-on files are new.
# Pin the version: never "latest". Test every new version with ./test.sh first.
ARG DOCUSEAL_VERSION=3.4.4
FROM docuseal/docuseal:${DOCUSEAL_VERSION}

COPY --chown=docuseal:docuseal ethyx_templates_pdf_controller.rb /app/app/controllers/api/
COPY --chown=docuseal:docuseal ethyx_routes.rb /app/config/initializers/
