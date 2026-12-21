# ETHYX DocuSeal image

The official DocuSeal free edition (`docuseal/docuseal`, AGPL-3.0) plus one
ETHYX add-on: an API command that creates a template from PDFs. The free
edition's API has no PDF upload; DocuSeal's own upload page does, and the
add-on calls the same code. No DocuSeal file is changed.

Setup, rollout and the decisions behind it: `docs/docuseal-setup.md`.

## Files

| File | What it is |
|---|---|
| `Dockerfile` | `FROM docuseal/docuseal:<version>`, copies the two add-on files in |
| `ethyx_templates_pdf_controller.rb` | `Api::EthyxTemplatesPdfController`, the add-on |
| `ethyx_routes.rb` | Adds the route through DocuSeal's `:routes` load hook |
| `test.sh` | Local test: builds the image, starts it with a throwaway Postgres, checks the add-on |
| `make_test_pdf.py` | Writes the one-page test PDF with a form field |
| `LICENSE` | AGPL-3.0 text, copied from DocuSeal |

## The command

`POST /api/ethyx/templates/pdf`, header `X-Auth-Token: <DocuSeal API key>`.

```json
{
  "name": "Contract package 2026-12-21",
  "external_id": "our contract id",
  "folder_name": "optional",
  "documents": [
    { "name": "main-contract.pdf", "file": "<base64 PDF>" }
  ]
}
```

- `200`: the template, in the same shape as `GET /api/templates/{id}`.
  Documents keep the order sent.
- `401`: no or wrong API key. `400`: `name` missing, or `documents`
  missing or empty. `422`: a document that is not an object or not a PDF, bad
  base64, an encrypted PDF, or more than 20 documents.
- A failed call leaves no template behind.

Form fields already in a PDF become template fields, as on the upload page.
A field keeps its PDF name only if the name is letters, digits, spaces and
hyphens (`ethyx-signature` yes, `ethyx_signature` no); otherwise the name is
empty. Our contract PDFs (Chromium) carry no form fields, so the backend
places the signature fields with `PUT /api/templates/{id}`.

## Test

```bash
ops/docuseal/test.sh                       # version from the Dockerfile
ops/docuseal/test.sh 3.4.5                 # another DocuSeal version
ops/docuseal/test.sh "" a.pdf b.pdf        # plus real PDFs as one template
```

Needs Docker, curl, openssl and python3. It removes everything it started.
Run it for every new DocuSeal version before the version goes to production:
the add-on uses DocuSeal internals (`Templates::CreateAttachments`,
`Templates::ProcessDocument`, `Templates::SerializeForApi`) that can change
between versions.

Last run: DocuSeal 3.4.4, 2026-12-21, all checks passed, including the ten
contract documents rendered by the backend's `ContractPdfService` with test
data.

## Licence

The add-on is AGPL-3.0, like DocuSeal, and its source has to be offered to
users of the service. It is published at the public repository named in
`docs/docuseal-setup.md` section 4. DocuSeal's additional term applies: the
DocuSeal attribution in its user interface stays.
