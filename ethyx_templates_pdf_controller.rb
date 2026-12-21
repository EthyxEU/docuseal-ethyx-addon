# frozen_string_literal: true

# ETHYX add-on to DocuSeal (AGPL-3.0).
#
# POST /api/ethyx/templates/pdf
#   name         template name (required)
#   external_id  caller's own id (optional)
#   folder_name  template folder (optional)
#   documents[]  { name:, file: <base64 PDF> } (required, at least one)
#
# Creates a template from PDFs with the same steps as DocuSeal's own upload
# page (TemplatesUploadsController#create), so form fields already in the PDF
# are picked up. Returns the template as GET /api/templates/:id does.
# Authorisation is DocuSeal's: X-Auth-Token through ApiBaseController.
module Api
  class EthyxTemplatesPdfController < ApiBaseController
    PDF_MAGIC = '%PDF-'
    MAX_DOCUMENTS = 20

    InvalidDocument = Class.new(StandardError)

    rescue_from InvalidDocument do |e|
      render json: { error: e.message }, status: :unprocessable_content
    end

    rescue_from Templates::CreateAttachments::PdfEncrypted do
      render json: { error: 'PDF is password protected' }, status: :unprocessable_content
    end

    def create
      files = []
      build_files(params.require(:documents), files)

      template = Template.new(account: current_account, author: current_user,
                              name: params.require(:name).to_s,
                              external_id: params[:external_id].presence,
                              source: :api)
      template.folder = TemplateFolders.find_or_create_by_name(current_user, params[:folder_name])

      authorize!(:create, template)

      Templates.maybe_assign_access(template)
      template.save!

      begin
        documents, = Templates::CreateAttachments.call(template, { files: }, extract_fields: true)

        template.schema = documents.map do |doc|
          { attachment_uuid: doc.uuid, name: FilenameUtils.basename(doc.blob[:filename]) }
        end
        template.fields = Templates::ProcessDocument.normalize_attachment_fields(template, documents)
        template.save!
      rescue StandardError
        # Same steps as the upload page, which has no transaction: remove the
        # half-built template so a failed call leaves nothing behind.
        template.destroy
        raise
      end

      WebhookUrls.enqueue_events(template, 'template.created')
      SearchEntries.enqueue_reindex(template)

      render json: Templates::SerializeForApi.call(template)
    ensure
      files.each { |f| f.tempfile.close! }
    end

    private

    # Appends to files as it goes, so create's ensure can close what was built.
    def build_files(documents, files)
      documents = Array.wrap(documents)

      raise InvalidDocument, 'documents must not be empty' if documents.empty?
      raise InvalidDocument, "at most #{MAX_DOCUMENTS} documents" if documents.size > MAX_DOCUMENTS

      documents.each_with_index do |doc, index|
        raise InvalidDocument, "documents[#{index}] must be an object" unless doc.is_a?(ActionController::Parameters)

        name = doc[:name].to_s.tr('/', '-').presence || "document-#{index + 1}"
        name = "#{name}.pdf" unless name.downcase.end_with?('.pdf')

        data = Base64.strict_decode64(doc[:file].to_s.delete("\n\r"))
        raise InvalidDocument, "documents[#{index}] is not a PDF" unless data.start_with?(PDF_MAGIC)

        tempfile = Tempfile.new(['ethyx', '.pdf'], binmode: true)
        tempfile.write(data)
        tempfile.rewind

        files << ActionDispatch::Http::UploadedFile.new(tempfile:, filename: name, type: 'application/pdf')
      rescue ArgumentError
        raise InvalidDocument, "documents[#{index}].file is not valid base64"
      end
    end
  end
end
