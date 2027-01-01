# Livraison publique du build validé par Arthur. Appel explicite uniquement.
# Seuls la version iOS 2.2.0 et son brouillon fr-FR sont modifiables.
module Fiche220
  extend self
  APP = "6775217627"
  VERSION = "2.2.0"
  BUILD = "1008"
  DIR = File.join(__dir__, "appstore_screens_v8")
  COPY = JSON.parse(File.read(File.join(DIR, "fr-FR.json")))
  TEXTS = COPY.slice("description", "keywords", "whatsNew", "promotionalText", "supportUrl")
  INFO = COPY.slice("name", "subtitle").merge("privacyPolicyUrl" => "https://delicieuxvernet.github.io/kiwio/confidentialite.html")
  PNG = Dir[File.join(DIR, "final_*.png")].sort
  DEVICE = "APP_IPHONE_67"

  def check(ok, detail)
    abort "Fiche 1008 : #{detail}" unless ok
  end

  def resource(path)
    status, res = req(:get, "/v1/#{path}")
    check(status == 200 && res["data"], "#{path} HTTP #{status}")
    res["data"]
  end

  def update(record, attrs)
    delta = attrs.reject { |k, v| record["attributes"][k] == v }
    return if delta.empty?
    type, id = record.values_at("type", "id")
    ok, = write("#{type} #{delta.keys.join(' ')}", :patch, "/v1/#{type}/#{id}",
                { data: { type: type, id: id, attributes: delta } })
    check(ok, "écriture de #{type} refusée")
  end

  def version
    versions = get_all("/v1/apps/#{APP}/appStoreVersions?limit=50")
    v = versions.find { |i| i.dig("attributes", "platform") == "IOS" && i.dig("attributes", "versionString") == VERSION }
    if !v && MODE == "new-version"
      check(versions.any? { |i| i.dig("attributes","versionString") == "2.1.1" &&
          i.dig("attributes","appStoreState") == "READY_FOR_SALE" }, "base publiée inattendue")
      ok, res = write("création 2.2.0", :post, "/v1/appStoreVersions",
        { data: { type: "appStoreVersions", attributes: { platform: "IOS", versionString: VERSION, releaseType: "AFTER_APPROVAL" },
                  relationships: { app: { data: { type: "apps", id: APP } } } } })
      check(ok, "création refusée")
      v = res["data"]
    end
    check(v, "version absente")
    state = v.dig("attributes","appStoreState")
    puts "VERSION #{VERSION} #{state} #{v.dig('attributes','releaseType')} #{v['id']}"
    if MODE != "app-audit"
      check(%w[PREPARE_FOR_SUBMISSION READY_FOR_REVIEW].include?(state), "état inattendu #{state}")
    end
    v
  end

  def loc(v)
    locs = get_all("/v1/appStoreVersions/#{v['id']}/appStoreVersionLocalizations?limit=50")
    x = locs.find { |i| i.dig("attributes", "locale") == "fr-FR" }
    check(x, "fiche française absente")
    x
  end

  def app_info
    records = get_all("/v1/apps/#{APP}/appInfos?limit=20")
    puts "INFOS #{records.map { |r| r.dig('attributes','appStoreState') }.join(' ')}"
    target = records.find { |r| %w[PREPARE_FOR_SUBMISSION READY_FOR_REVIEW].include?(r.dig("attributes","appStoreState")) }
    check(target, "fiche modifiable introuvable")
    item = get_all("/v1/appInfos/#{target['id']}/appInfoLocalizations?limit=20").find { |i| i.dig("attributes","locale") == "fr-FR" }
    check(item, "nom et sous-titre français absents")
    item
  end

  def verify_text(v)
    text = loc(v)["attributes"]
    info = app_info["attributes"]
    missing = (TEXTS.merge(INFO)).reject { |k,value| (TEXTS.key?(k) ? text : info)[k].to_s.gsub("\r\n","\n") == value }.keys
    check(missing.empty?, "champs différents #{missing.join(' ')}")
    puts "FICHE fr-FR conforme, #{TEXTS.size + INFO.size} champs relus"
  end

  def offer_summary
    get_all("/v1/apps/#{APP}/subscriptionGroups?limit=200").each do |g|
      get_all("/v1/subscriptionGroups/#{g['id']}/subscriptions?limit=50").each do |sub|
        next unless sub.dig("attributes","state") == "APPROVED"
        get_all("/v1/subscriptions/#{sub['id']}/offerCodes?limit=200").each do |offer|
          next unless offer.dig("attributes","active")
          a = offer["attributes"].slice("offerMode","duration","autoRenewEnabled","customerEligibilities")
          codes = get_all("/v1/subscriptionOfferCodes/#{offer['id']}/customCodes?limit=200")
          a["lots"] = codes.select { |i| i.dig("attributes","active") }.map { |i| i["attributes"].slice("expirationDate","numberOfCodes") }
          puts "OFFRE #{sub.dig('attributes','productId')} #{JSON.generate(a)}"
        end
      end
    end
  end

  def run(app)
    check(app == APP && ENV["VERSION_STRING"] == VERSION && ENV["BUILD"] == BUILD, "mauvaise cible")
    status, data = req(:get, "/v1/builds?filter[app]=#{APP}&filter[version]=#{BUILD}&include=preReleaseVersion&limit=10")
    check(status == 200, "lecture du build HTTP #{status}")
    train = data.fetch("included", []).find { |r| r["type"] == "preReleaseVersions" && r.dig("attributes","version") == VERSION }
    check(train, "train de version absent")
    b = data["data"].find { |i| i.dig("attributes","version") == BUILD && !i.dig("attributes","expired") &&
        i.dig("attributes","processingState") == "VALID" &&
        i.dig("relationships","preReleaseVersion","data","id") == train["id"] }
    check(b, "build 1008 non valide")
    v = version
    case MODE
    when "new-version"
      update(v, "releaseType" => "AFTER_APPROVAL")
      update(loc(v), TEXTS)
      update(app_info, INFO)
      verify_text(v)
      offer_summary
    when "apply-app"
      verify_text(v)
      check(ENV["RELEASE_TYPE"] == "AFTER_APPROVAL", "publication automatique attendue")
      check(%w[REVIEW_CONTACT_PHONE DEMO_ACCOUNT_PASSWORD].all? { |k| !ENV[k].to_s.empty? }, "dossier incomplet")
      return # Notes et rattachement via le mode apply-app commun.
    else
      abort "Fiche 1008 : opération inattendue"
    end
    exit 0
  end
end
