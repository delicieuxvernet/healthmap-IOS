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

  # Vérification en lecture seule. Ne journalise aucun code de remise existant.
  def offer_summary(check_prices: false)
    names = %w[KIWIO50 KIWIO20]
    get_all("/v1/apps/#{APP}/subscriptionGroups?limit=200").each do |g|
      get_all("/v1/subscriptionGroups/#{g['id']}/subscriptions?limit=50").each do |sub|
        next unless sub.dig("attributes","state") == "APPROVED"
        if check_prices && sub.dig("attributes","productId") == "healthmap_annual"
          points = get_all("/v1/subscriptions/#{sub['id']}/pricePoints?filter[territory]=FRA&limit=200&fields[subscriptionPricePoints]=customerPrice")
          values = points.map { |p| p.dig("attributes","customerPrice").to_f }
          [15, 24].each { |price| puts "OFFRE tarif annuel FRA #{price} EUR disponible=#{values.include?(price)}" }
        end
        get_all("/v1/subscriptions/#{sub['id']}/offerCodes?limit=200").each do |offer|
          next unless offer.dig("attributes","active")
          a = offer["attributes"].slice("offerMode","duration","autoRenewEnabled","customerEligibilities")
          codes = get_all("/v1/subscriptionOfferCodes/#{offer['id']}/customCodes?limit=200")
          codes.each { |i| names.delete(i.dig("attributes","customCode")) if i.dig("attributes","active") }
          a["lots"] = codes.select { |i| i.dig("attributes","active") }.map { |i| i["attributes"].slice("expirationDate","numberOfCodes") }
          puts "OFFRE #{sub.dig('attributes','productId')} #{JSON.generate(a)}"
        end
      end
    end
    puts "OFFRE noms non utilisés sur les abonnements approuvés #{names.join(' ')}" if check_prices
  end

  def set_for(v)
    sets = get_all("/v1/appStoreVersionLocalizations/#{loc(v)['id']}/appScreenshotSets?limit=50")
    sets.find { |s| s.dig("attributes","screenshotDisplayType") == DEVICE }
  end

  def shots(set)
    get_all("/v1/appScreenshotSets/#{set['id']}/appScreenshots?limit=50")
  end

  def names(items)
    items.map { |i| i.dig("attributes","fileName") }
  end

  def matches?(shot, path)
    a = shot["attributes"]
    return false unless a["fileName"] == File.basename(path) && a["fileSize"] == File.size(path)
    a["sourceFileChecksum"].to_s.empty? || a["sourceFileChecksum"].downcase == Digest::MD5.file(path).hexdigest
  end

  def import_shots(v)
    set = set_for(v)
    unless set
      ok, res = write("création #{DEVICE}", :post, "/v1/appScreenshotSets",
        { data: { type: "appScreenshotSets", attributes: { screenshotDisplayType: DEVICE },
                  relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc(v)["id"] } } } } })
      check(ok, "création du groupe refusée")
      set = res["data"]
    end
    # Limiter le remplacement aux doublons hérités dans le brouillon.
    old_v = get_all("/v1/apps/#{APP}/appStoreVersions?limit=50").find { |i|
      i.dig("attributes","versionString") == "2.1.1" && i.dig("attributes","platform") == "IOS" }
    check(old_v && v["id"] != old_v["id"], "version source introuvable")
    live = set_for(old_v)
    check(live && live["id"] != set["id"], "jeu de captures partagé")
    base = shots(live)
    current = shots(set)
    check((current.map { |i| i["id"] } & base.map { |i| i["id"] }).empty?, "capture partagée")
    keep, inherited = current.partition { |i| PNG.any? { |p| matches?(i,p) } }
    puts "CAPTURES #{current.size} dans le brouillon, #{keep.size} déjà conformes"
    check(inherited.all? { |i| base.any? { |x| x["attributes"].values_at("fileName","fileSize") ==
      i["attributes"].values_at("fileName","fileSize") } }, "capture inconnue dans le brouillon")
    check(names(keep).uniq.size == keep.size, "doublon dans le brouillon")
    ids = PNG.map do |path|
      present = keep.find { |i| matches?(i,path) }
      next present["id"] if present
      if inherited.size + keep.size >= 10
        code, = req(:delete, "/v1/appScreenshots/#{inherited.shift['id']}")
        check(code == 204, "remplacement refusé #{code}")
      end
      id = upload_app_screenshot(set["id"],path)
      check(id, "échec de transfert")
      keep << { "id" => id, "attributes" => {} }
      id
    end
    inherited.each do |i|
      code, = req(:delete, "/v1/appScreenshots/#{i['id']}")
      check(code == 204, "remplacement refusé #{code}")
    end
    ok, = write("ordre des 7 captures", :patch, "/v1/appScreenshotSets/#{set['id']}/relationships/appScreenshots",
      { data: ids.map { |id| { type: "appScreenshots", id: id } } })
    check(ok, "ordre refusé")
    check(shots(live).map { |x| x["id"] } == base.map { |x| x["id"] }, "contrôle de la 2.1.1")
  end

  def verify_shots(v)
    set = set_for(v)
    check(set, "captures absentes")
    12.times do
      current = shots(set)
      states = current.map { |i| i.dig("attributes","assetDeliveryState","state") }
      puts "CAPTURES #{states.join(' ')}"
      if current.size == 7 && states.all? { |s| s == "COMPLETE" }
        check(current.zip(PNG).all? { |i,path| matches?(i,path) }, "fichier ou ordre différent")
        puts "PREUVE #{names(current).join(' ')}"
        return
      end
      check(!states.include?("FAILED"), "capture refusée")
      sleep 5
    end
    abort "Fiche 1008 : traitement des captures incomplet"
  end

  def check_draft(v, id)
    items = get_all("/v1/reviewSubmissions/#{id}/items?include=appStoreVersion&limit=50")
    check(items.size == 1 && items.first.dig("relationships","appStoreVersion","data","id") == v["id"],
          "la soumission doit contenir seulement la 2.2.0")
    puts "DOSSIER #{id} version unique #{v['id']} #{items.first.dig('attributes','state')}"
  end

  def stage(v)
    drafts = get_all("/v1/apps/#{APP}/reviewSubmissions?limit=100").select { |d| d.dig("attributes","platform") == "IOS" &&
       d.dig("attributes","state") == "READY_FOR_REVIEW" }
    check(drafts.size <= 1, "plusieurs dossiers ouverts")
    draft = drafts.first
    if !draft
      ok, res = write("brouillon 2.2.0", :post, "/v1/reviewSubmissions",
        { data: { type: "reviewSubmissions", attributes: { platform: "IOS" },
                  relationships: { app: { data: { type: "apps", id: APP } } } } })
      check(ok, "création du dossier refusée")
      draft = res["data"]
    end
    id = draft["id"]
    if get_all("/v1/reviewSubmissions/#{id}/items?limit=50").empty?
      ok, = write("ajout de la version 2.2.0", :post, "/v1/reviewSubmissionItems",
        { data: { type: "reviewSubmissionItems", relationships: {
          reviewSubmission: { data: { type: "reviewSubmissions", id: id } },
          appStoreVersion: { data: { type: "appStoreVersions", id: v["id"] } } } } })
      check(ok, "version non attachée au dossier")
    end
    check_draft(v,id)
  end

  def review(v, build)
    check(v.dig("attributes","releaseType") == "AFTER_APPROVAL", "publication non automatique")
    check(resource("appStoreVersions/#{v['id']}/build")["id"] == build["id"], "mauvais build attaché")
    a = resource("appStoreVersions/#{v['id']}/appStoreReviewDetail")["attributes"]
    check(a["demoAccountRequired"] && a["notes"].to_s.include?("NEW IN 2.2.0") &&
      %w[contactEmail contactPhone demoAccountName].all? { |attr| !a[attr].to_s.empty? }, "dossier de vérification incomplet")
    check(PNG.size == 7 && PNG.all? { |p| File.binread(p,26).unpack("@16NN@25C") == [1290,2796,2] }, "fichiers PNG inattendus")
    puts "PREUVE build #{BUILD} valide et attaché, dossier de démonstration complet"
    verify_text(v)
    import_shots(v) if MODE == "screenshots"
    verify_shots(v)
    stage(v) if MODE == "stage-version"
    return unless MODE == "send-submission"
    id = ENV.fetch("SUBMISSION_ID")
    check(get_all("/v1/apps/#{APP}/reviewSubmissions?limit=100").any? { |s|
      s["id"] == id && s.dig("attributes","state") == "READY_FOR_REVIEW" &&
      s.dig("attributes","platform") == "IOS" }, "dossier inattendu")
    check_draft(v,id)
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
    if MODE == "audit"
      offer_summary(check_prices: true)
      exit 0
    end
    v = version
    case MODE
    when "new-version"
      update(v, "releaseType" => "AFTER_APPROVAL")
      update(loc(v), TEXTS)
      update(app_info, INFO)
      verify_text(v)
      offer_summary
    when "screenshots", "stage-version", "send-submission", "app-audit"
      review(v,b)
      return if MODE == "send-submission" # Envoi commun après les vérifications.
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
