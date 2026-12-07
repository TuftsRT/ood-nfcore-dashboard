# frozen_string_literal: true

class NfPipelinesController < ApplicationController
  def index
    @groups = discover_groups
  end

  private

  def discover_groups
    # Use the full system app list (not nav-filtered), so apps with empty
    # category remain discoverable here even if hidden from navigation.
    source_apps =
      if respond_to?(:sys_apps) && sys_apps.present?
        sys_apps
      else
        nav_sys_apps
      end

    # Pipelines may also live in the nested pipelines folder
    # (/var/www/ood/apps/sys/ood-nfcore-pipelines/<app>). The initializer
    # patches SysRouter.apps to include them already; this is a belt-and-braces
    # lookup so the page still finds them, de-duplicated by app name.
    source_apps = (source_apps + nested_pipeline_apps).uniq { |app| app.router.name.to_s }
    # Make sure batch connect apps are BatchConnect::App (plain OodApp has no links).
    source_apps = source_apps.map do |app|
      app.is_a?(BatchConnect::App) || !app.batch_connect_app? ? app : BatchConnect::App.new(router: app.router)
    end

    apps = source_apps.select(&:batch_connect_app?).select do |app|
      app.router.name.to_s.start_with?('nf-core-')
    end

    grouped = Hash.new { |h, k| h[k] = {} }

    apps.each do |app|
      manifest = app.manifest
      subcategory = manifest.subcategory.to_s.strip
      subcategory = 'other' if subcategory.empty?

      title, version = parse_name(manifest.name.to_s, app.router.name.to_s)
      key = title.downcase

      grouped[subcategory][key] ||= { title: title.downcase, versions: [] }
      grouped[subcategory][key][:versions] << { label: version, app: app }
    end

    grouped.keys.sort.map do |subcat|
      pipelines = grouped[subcat].values.map do |p|
        p[:versions].uniq! { |v| v[:app].router.name }
        p[:versions].sort_by! { |v| version_sort_key(v[:label]) }
        p[:versions].reverse!
        p
      end.sort_by { |p| p[:title] }

      { name: subcat.downcase, pipelines: pipelines }
    end
  end

  def nested_pipeline_apps
    return [] unless defined?(NfCorePipelines)

    NfCorePipelines.app_names
                   .map { |name| NfCorePipelines.build_app(SysRouter.new(name)) }
                   .select(&:accessible?)
  rescue StandardError => e
    Rails.logger.warn("nf-core: failed to scan #{NfCorePipelines.base_path}: #{e.message}")
    []
  end

  def parse_name(manifest_name, app_name)
    name = manifest_name.to_s.strip
    name = app_name.sub(/^nf-core-/, '') if name.empty?
    m = name.match(/(v?\d+(?:\.\d+)+)\s*\z/)
    version = m ? m[1] : ''
    version = "v#{version}" unless version.empty? || version.start_with?('v')
    title = m ? name.sub(/(v?\d+(?:\.\d+)+)\s*\z/, '').strip : name
    [title.empty? ? app_name : title, version]
  end

  def version_sort_key(version_label)
    return [0, 0, 0] if version_label.to_s.empty?

    numeric = version_label.to_s.sub(/^v/i, '')
    pieces = numeric.split('.').map { |piece| piece.to_i }
    (pieces + [0, 0, 0])[0, 3]
  end
end
