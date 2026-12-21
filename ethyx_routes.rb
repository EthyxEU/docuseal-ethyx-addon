# frozen_string_literal: true

# ETHYX add-on to DocuSeal (AGPL-3.0).
# Adds POST /api/ethyx/templates/pdf. DocuSeal's config/routes.rb ends with
# ActiveSupport.run_load_hooks(:routes, self), so routes added here are drawn
# inside DocuSeal's own route set.
ActiveSupport.on_load(:routes) do
  namespace :api, defaults: { format: :json } do
    post 'ethyx/templates/pdf', to: 'ethyx_templates_pdf#create', as: :ethyx_templates_pdf
  end
end
