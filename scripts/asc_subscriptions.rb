#!/usr/bin/env ruby
# Pilote les abonnements App Store via l'API officielle App Store Connect.
# L'éditeur de prix de l'UI App Store Connect (shadow DOM) n'est pas automatisable ;
# l'API, elle, expose prix/localisations/disponibilité ET renvoie l'erreur exacte
# si un accord (ex. vérification DSA) bloque l'écriture.
#
#   MODE=audit : lit et rapporte l'état complet des abonnements (aucune écriture)
#   MODE=apply : fixe les prix validés (0,99 € hebdo / 4,99 € mensuel /
#                50 € annuel, base FRA,
#                autres territoires égalisés par Apple), crée localisation fr-FR et
#                disponibilité manquantes, essai gratuit 7 j, rafraîchit la capture
#                App Review si son checksum change — puis relit l'état.
#   MODE=offers : crée les codes promo (NAIA = 3 mois offerts / LANCEMENT50 = -50%).

require "base64"
require "digest"
require "jwt"
require "json"
require "net/http"
require "openssl"

BUNDLE_ID = "fr.healthmap.app"
TARGETS = {
  # Même service Premium, seules la durée et la facturation changent :
  # Apple recommande donc le même niveau pour obtenir un crossgrade.
  "healthmap_weekly"  => { price: "0.99",  name: "Kiwio Hebdo",   period: "ONE_WEEK",  level: 1 },
  # Produit jamais vendu, conservé pour l'audit : depuis le 18 août 2026 seules
  # deux formules sont commercialisées (hebdo + annuel). Le mensuel existe
  # encore côté App Store Connect (état READY_TO_SUBMIT, jamais soumis) ; on le
  # garde ici pour que MODE=audit continue de le voir et de le décrire.
  "healthmap_monthly" => { price: "4.99",  name: "Kiwio Mensuel", period: "ONE_MONTH", level: 1 },
  # 30 € depuis le 21 août 2026 (était 50 €) : à 0,99 €/sem l'hebdo revenait à
  # 51,48 € l'an, l'annuel n'était donc que 3 % moins cher et le paywall n'avait
  # aucun argument à afficher. À 30 € l'écart devient réel (−42 %).
  "healthmap_annual"  => { price: "30.00", name: "Kiwio Annuel",  period: "ONE_YEAR",  level: 1 },
}.freeze
SUBSCRIPTION_DESCRIPTION = "Kiwio Premium : jusqu’à 30 scans par jour, tendances et plan détaillés.".freeze
# OPTIONS : « CLE=valeur,CLE2=valeur2 » injectées dans l'environnement.
# `workflow_dispatch` plafonne à 10 entrées : une seule sert donc de fourre-tout
# pour les réglages rares (PRICE, TESTER_DURATION, TESTER_CODE…), au lieu d'en
# ajouter une par besoin. Lu AVANT les constantes ci-dessous pour pouvoir aussi
# porter ONLY_PRODUCT.
ENV["OPTIONS"].to_s.split(",").each do |pair|
  key, value = pair.split("=", 2)
  next if key.nil? || value.nil?
  ENV[key.strip] = value.strip
end

# ONLY_PRODUCT : si défini, apply ne configure QUE ce produit (les autres intacts).
ONLY_PRODUCT = ENV["ONLY_PRODUCT"].to_s.strip
MODE = (ENV["MODE"] || "audit").downcase
BASE = "https://api.appstoreconnect.apple.com"

KEY = OpenSSL::PKey::EC.new(File.read(ENV.fetch("ASC_KEY_PATH")))

def token
  now = Time.now.to_i
  JWT.encode(
    { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1" },
    KEY, "ES256", { kid: ENV.fetch("ASC_KEY_ID") }
  )
end

def req(method, path, body = nil)
  uri = path.start_with?("http") ? URI(path) : URI(BASE + path)
  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = true
  http.read_timeout = 60
  klass = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch,
            delete: Net::HTTP::Delete }.fetch(method)
  r = klass.new(uri)
  r["Authorization"] = "Bearer #{token}"
  r["Content-Type"] = "application/json"
  r.body = JSON.generate(body) if body
  res = http.request(r)
  parsed =
    if res.body.nil? || res.body.empty?
      nil
    else
      begin
        JSON.parse(res.body)
      rescue JSON::ParserError
        res.body
      end
    end
  [res.code.to_i, parsed]
end

def get_all(path)
  data = []
  url = path
  while url
    code, body = req(:get, url)
    abort_with("GET #{url}", code, body) unless code == 200
    data.concat(body["data"])
    url = body.dig("links", "next")
  end
  data
end

def abort_with(what, code, body)
  puts "ERREUR FATALE #{what} -> HTTP #{code}"
  puts(body.is_a?(String) ? body : JSON.pretty_generate(body))
  exit 1
end

# Écritures : on log l'erreur complète (c'est le diagnostic recherché) sans avorter,
# pour dérouler toutes les étapes et avoir l'image complète en un run.
def write(what, method, path, body)
  code, resp = req(method, path, body)
  if (200..299).cover?(code)
    puts "  OK  #{what} (HTTP #{code})"
    [true, resp]
  else
    puts "  ÉCHEC #{what} -> HTTP #{code}"
    puts(resp.is_a?(String) ? resp : JSON.pretty_generate(resp))
    [false, resp]
  end
end

# États d'une version App Store qui restent ÉDITABLES / re-soumissibles.
# Après un refus Apple la version passe REJECTED (pas PREPARE_FOR_SUBMISSION) :
# on doit quand même pouvoir la retrouver pour rattacher un build et re-soumettre.
EDITABLE_VERSION_STATES = %w[
  PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED METADATA_REJECTED
  INVALID_BINARY PENDING_CONTRACT
].freeze

# Retourne [version_id, attributes] de la version éditable (1.0), ou nil.
def find_editable_version(app_id)
  code, v = req(:get, "/v1/apps/#{app_id}/appStoreVersions?limit=10" \
    "&fields[appStoreVersions]=versionString,appStoreState,platform,releaseType")
  return nil unless code == 200 && v["data"]&.any?
  cible = ENV["VERSION_STRING"].to_s
  unless cible.empty?
    version = v["data"].find do |x|
      x.dig("attributes", "versionString") == cible && x.dig("attributes", "platform") == "IOS" &&
        EDITABLE_VERSION_STATES.include?(x.dig("attributes", "appStoreState"))
    end
    return version && [version["id"], version["attributes"]]
  end
  hit = v["data"].find { |x| EDITABLE_VERSION_STATES.include?(x.dig("attributes", "appStoreState")) }
  hit ||= v["data"][0]
  [hit["id"], hit["attributes"]]
end

def sub_snapshot(sub_id)
  code, body = req(:get, "/v1/subscriptions/#{sub_id}")
  return { error: code } unless code == 200
  a = body["data"]["attributes"]
  snap = {
    id: sub_id, name: a["name"], productId: a["productId"], state: a["state"],
    period: a["subscriptionPeriod"], groupLevel: a["groupLevel"],
  }

  locs = get_all("/v1/subscriptions/#{sub_id}/subscriptionLocalizations?limit=50")
  snap[:localizations] = locs.map do |l|
    a = l["attributes"]
    { locale: a["locale"], name: a["name"], state: a["state"], hasDescription: !a["description"].to_s.strip.empty? }
  end

  # Territoire du relevé de prix. La France par défaut, mais StoreKit sert le
  # prix du STOREFRONT de l'appareil : pour comprendre un prix vu en dollars sur
  # un TestFlight, il faut pouvoir lire un autre territoire (TERRITORY=USA).
  territoire = ENV["TERRITORY"].to_s.strip.empty? ? "FRA" : ENV["TERRITORY"].to_s.strip.upcase
  code, pr = req(:get, "/v1/subscriptions/#{sub_id}/prices?filter[territory]=#{territoire}&include=subscriptionPricePoint&limit=200")
  snap[:territoire] = territoire
  snap[:prices_fra] =
    if code == 200
      incl = (pr["included"] || []).to_h { |i| [i["id"], i] }
      pr["data"].map do |p|
        pp_id = p.dig("relationships", "subscriptionPricePoint", "data", "id")
        { startDate: p.dig("attributes", "startDate"), preserved: p.dig("attributes", "preserved"),
          customerPrice: incl.dig(pp_id, "attributes", "customerPrice") }
      end
    else
      { error: code, body: pr }
    end

  # Nombre de prix tous territoires confondus : ~175 attendus quand la grille est
  # complète ; 1 = prix base seul, jamais égalisé (cause plausible de MISSING_METADATA).
  snap[:pricesAllTerritoriesCount] = get_all("/v1/subscriptions/#{sub_id}/prices?limit=200").size

  code, av = req(:get, "/v1/subscriptions/#{sub_id}/subscriptionAvailability")
  if code == 200 && av["data"]
    avail_id = av.dig("data", "id")
    terr_count = get_all("/v1/subscriptionAvailabilities/#{avail_id}/availableTerritories?limit=200&fields[territories]=currency").size
    snap[:availability] = { id: avail_id,
                            availableInNewTerritories: av.dig("data", "attributes", "availableInNewTerritories"),
                            territoriesCount: terr_count }
  else
    snap[:availability] = "aucune (HTTP #{code})"
  end

  offers = get_all("/v1/subscriptions/#{sub_id}/introductoryOffers?limit=200")
  snap[:introOffers] = offers.map { |o| o["attributes"].slice("duration", "offerMode", "numberOfPeriods") }.uniq
  snap[:introOfferTerritoriesCount] = offers.size

  # HTTP 200 avec data:null = pas de screenshot ; un screenshot réservé mais
  # jamais committé (AWAITING_UPLOAD) compte aussi comme métadonnée manquante.
  code, shot = req(:get, "/v1/subscriptions/#{sub_id}/appStoreReviewScreenshot")
  snap[:reviewScreenshot] =
    if code == 200 && shot["data"]
      { id: shot["data"]["id"] }.merge(shot["data"]["attributes"] || {})
    else
      "absent (HTTP #{code})"
    end
  snap
end

def upload_review_screenshot(sub_id, png_path)
  bytes = File.binread(png_path)
  ok, resp = write("réservation screenshot (#{bytes.bytesize} o)", :post, "/v1/subscriptionAppStoreReviewScreenshots",
    { data: { type: "subscriptionAppStoreReviewScreenshots",
              attributes: { fileName: File.basename(png_path), fileSize: bytes.bytesize },
              relationships: { subscription: { data: { type: "subscriptions", id: sub_id } } } } })
  return false unless ok

  shot_id = resp["data"]["id"]
  (resp["data"]["attributes"]["uploadOperations"] || []).each do |op|
    uri = URI(op["url"])
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    put = Net::HTTP::Put.new(uri)
    (op["requestHeaders"] || []).each { |h| put[h["name"]] = h["value"] }
    put.body = bytes[op["offset"], op["length"]]
    res = http.request(put)
    unless (200..299).cover?(res.code.to_i)
      puts "  ÉCHEC upload chunk -> HTTP #{res.code} #{res.body.to_s[0, 300]}"
      return false
    end
  end

  ok, = write("commit screenshot", :patch, "/v1/subscriptionAppStoreReviewScreenshots/#{shot_id}",
    { data: { type: "subscriptionAppStoreReviewScreenshots", id: shot_id,
              attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) } } })
  ok
end

# Upload d'une capture d'écran de fiche App Store (appScreenshots) :
# réservation -> PUT des chunks -> commit MD5. Renvoie l'id ou nil.
def upload_app_screenshot(set_id, png_path)
  bytes = File.binread(png_path)
  ok, resp = write("réservation #{File.basename(png_path)} (#{bytes.bytesize} o)", :post, "/v1/appScreenshots",
    { data: { type: "appScreenshots",
              attributes: { fileName: File.basename(png_path), fileSize: bytes.bytesize },
              relationships: { appScreenshotSet: { data: { type: "appScreenshotSets", id: set_id } } } } })
  return nil unless ok

  sid = resp["data"]["id"]
  (resp["data"]["attributes"]["uploadOperations"] || []).each do |op|
    uri = URI(op["url"])
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    put = Net::HTTP::Put.new(uri)
    (op["requestHeaders"] || []).each { |h| put[h["name"]] = h["value"] }
    put.body = bytes[op["offset"], op["length"]]
    res = http.request(put)
    unless (200..299).cover?(res.code.to_i)
      puts "  ÉCHEC chunk -> HTTP #{res.code} #{res.body.to_s[0, 200]}"
      return nil
    end
  end

  ok2, = write("commit #{File.basename(png_path)}", :patch, "/v1/appScreenshots/#{sid}",
    { data: { type: "appScreenshots", id: sid,
              attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) } } })
  ok2 ? sid : nil
end

# Renvoie [id, prix_réel] du point de prix FRA le plus proche de `price`
# (Apple n'a pas toujours un point exact, ex. 30,00 € → 29,99 €). Nil si aucun.
def find_price_point(sub_id, price)
  target = price.to_f
  best = nil
  url = "/v1/subscriptions/#{sub_id}/pricePoints?filter[territory]=FRA&limit=200&fields[subscriptionPricePoints]=customerPrice"
  while url
    code, body = req(:get, url)
    abort_with("pricePoints", code, body) unless code == 200
    body["data"].each do |p|
      cp = p.dig("attributes", "customerPrice")
      next unless cp
      dist = (cp.to_f - target).abs
      best = { id: p["id"], price: cp, dist: dist } if best.nil? || dist < best[:dist]
    end
    url = body.dig("links", "next")
  end
  best ? [best[:id], best[:price]] : nil
end

# ── Helpers codes promo (offer codes) ───────────────────────────────────────
# Grille [ [territoire, pricePointId], ... ] pour un prix cible, depuis les
# égalisations du point FRA le plus proche. Renvoie [grid, prix_FRA_retenu].
# Le territoire d'un price point est encodé dans son id (base64 de
# {"s":sub,"t":TERRITOIRE,"p":num}) — plus fiable que de demander la relation.
def territory_of(price_point_id)
  JSON.parse(Base64.decode64(price_point_id))["t"]
rescue StandardError
  nil
end

def offer_price_grid(sub_id, target_price)
  found = find_price_point(sub_id, target_price)
  return [[], nil] if found.nil?
  fra_id, real = found
  grid = { (territory_of(fra_id) || "FRA") => fra_id }
  eqs = get_all("/v1/subscriptionPricePoints/#{fra_id}/equalizations?limit=200&fields[subscriptionPricePoints]=customerPrice")
  eqs.each do |p|
    terr = territory_of(p["id"])
    grid[terr] ||= p["id"] if terr
  end
  [grid.to_a, real]
end

# Un offer code exige une relation prices avec, PAR territoire, un
# subscriptionOfferCodePrices (territory + price point) placé dans `included`
# et référencé par un id de corrélation client (ici "p-<territoire>").
# Apple exige un id de corrélation local au format ${...} pour la création inline.
# FREE_TRIAL : subscriptionPricePoint DOIT être absent (offre gratuite, aucun prix) ;
# PAY_AS_YOU_GO / PAY_UP_FRONT : on fournit le point de prix réduit par territoire.
def build_offer_prices(grid, with_price_point)
  data = grid.map { |terr, _| { type: "subscriptionOfferCodePrices", id: "${#{terr}}" } }
  included = grid.map do |terr, pp_id|
    rel = { territory: { data: { type: "territories", id: terr } } }
    rel[:subscriptionPricePoint] = { data: { type: "subscriptionPricePoints", id: pp_id } } if with_price_point
    { type: "subscriptionOfferCodePrices", id: "${#{terr}}", relationships: rel }
  end
  [data, included]
end

def create_offer_code(sub_id, name, attrs, grid)
  prices_data, included = build_offer_prices(grid, attrs[:offerMode] != "FREE_TRIAL")
  write("offer code « #{name} » (#{grid.size} territoires)", :post, "/v1/subscriptionOfferCodes",
    { data: { type: "subscriptionOfferCodes",
              attributes: attrs.merge(name: name),
              relationships: {
                subscription: { data: { type: "subscriptions", id: sub_id } },
                prices: { data: prices_data } } },
      included: included })
end

# `active` est interdit à la création (il devient contrôlable en PATCH ensuite).
def create_custom_code(offer_code_id, code, n, expiration)
  write("custom code « #{code} » x#{n}", :post, "/v1/subscriptionOfferCodeCustomCodes",
    { data: { type: "subscriptionOfferCodeCustomCodes",
              attributes: { customCode: code, numberOfCodes: n, expirationDate: expiration },
              relationships: { offerCode: { data: { type: "subscriptionOfferCodes", id: offer_code_id } } } } })
end

def custom_codes_of(offer_code_id)
  code, body = req(:get, "/v1/subscriptionOfferCodes/#{offer_code_id}/customCodes?limit=200")
  code == 200 ? body["data"].map { |c| c.dig("attributes", "customCode") } : []
end

# ── 1. App + groupes ─────────────────────────────────────────────────────────
code, body = req(:get, "/v1/apps?filter[bundleId]=#{BUNDLE_ID}")
abort_with("apps", code, body) unless code == 200 && body["data"]&.any?
app_id = body["data"][0]["id"]
puts "App #{BUNDLE_ID} -> #{app_id} | MODE=#{MODE}"

if ENV["FICHE_221"] == "1010"
  require_relative "fiche_220"
  Fiche221.run(app_id)
end

# ── MODE auto-submit : attendre un build, le rattacher, soumettre ───────────
#    Tourne seul dans GitHub (aucun ordinateur allumé) : attend que le build
#    BUILD soit traité par Apple (VALID), puis enchaîne apply-app
#    (AFTER_APPROVAL), stage-version et send-submission. Demande d'Arthur du
#    12 oct. 2026 : « je ne veux rien faire, éteins l'ordinateur ».
if MODE == "auto-submit"
  numero = ENV["BUILD"].to_s
  abort_with("auto-submit", 0, "BUILD manquant") if numero.empty?
  limite = Time.now + 140 * 60
  loop do
    code, b = req(:get, "/v1/builds?filter[app]=#{app_id}&filter[version]=#{numero}&limit=5")
    etat = code == 200 && b["data"].first ? b["data"].first.dig("attributes", "processingState") : nil
    puts "#{Time.now.utc.strftime("%H:%M")} build ##{numero} : #{etat || "pas encore reçu"}"
    $stdout.flush
    break if etat == "VALID"
    abort_with("auto-submit", 0, "build #{etat}") if %w[FAILED INVALID].include?(etat)
    abort_with("auto-submit", 0, "délai dépassé") if Time.now > limite
    sleep 60
  end
  lancer = lambda do |mode, extra = {}|
    sortie = IO.popen(ENV.to_h.merge("MODE" => mode).merge(extra), ["ruby", __FILE__], err: [:child, :out], &:read)
    puts sortie
    [$?.success?, sortie]
  end
  ok, sortie = lancer.call("apply-app", "RELEASE_TYPE" => "AFTER_APPROVAL")
  abort_with("auto-submit", 0, "apply-app") unless ok && sortie.include?("##{numero}")
  ok, sortie = lancer.call("stage-version")
  dossier = sortie[/Brouillon (\S+) :/, 1]
  abort_with("auto-submit", 0, "stage-version") unless ok && dossier
  ok, = lancer.call("send-submission", "SUBMISSION_ID" => dossier)
  exit(ok ? 0 : 1)
end

# ── MODE trial-from : essai gratuit 7 j de l'annuel à partir d'une date ─────
#    Reprend l'essai après l'offre de lancement (17,99 € du 13 au 31 oct. 2026,
#    décision d'Arthur du 12 oct. : essai 7 j SEULEMENT à partir du 1er nov.).
#    Option START=AAAA-MM-JJ (défaut 2026-11-01). Idempotent : un territoire qui
#    a déjà un essai partant de cette date est sauté. Sans date de fin.
if MODE == "trial-from"
  debut = ENV["START"] || "2026-11-01"
  annuel = nil
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      annuel = s["id"] if s.dig("attributes", "productId") == "healthmap_annual"
    end
  end
  abort_with("trial-from", 0, "annuel introuvable") unless annuel
  existants = []
  url = "/v1/subscriptions/#{annuel}/introductoryOffers?include=territory&limit=200"
  while url
    code, io = req(:get, url)
    abort_with("intro", code, io) unless code == 200
    existants.concat(io["data"])
    url = io.dig("links", "next")
  end
  territoires = existants.map { |o| o.dig("relationships", "territory", "data", "id") }.compact.uniq
  deja = existants.select { |o| o.dig("attributes", "offerMode") == "FREE_TRIAL" && o.dig("attributes", "startDate") == debut }
                  .map { |o| o.dig("relationships", "territory", "data", "id") }
  ok_n = 0
  echecs = []
  (territoires - deja).each do |t|
    code, body = req(:post, "/v1/subscriptionIntroductoryOffers",
      { data: { type: "subscriptionIntroductoryOffers",
                attributes: { duration: "ONE_WEEK", offerMode: "FREE_TRIAL", numberOfPeriods: 1, startDate: debut },
                relationships: { subscription: { data: { type: "subscriptions", id: annuel } },
                                 territory: { data: { type: "territories", id: t } } } } })
    if (200..299).cover?(code)
      ok_n += 1
    else
      echecs << t
      puts "  #{t} : HTTP #{code} #{(body.is_a?(Hash) ? body["errors"]&.first&.dig("detail") : body).to_s[0, 200]}" if echecs.size <= 5
    end
  end
  puts "Essai 7 j dès le #{debut} : #{ok_n} créé(s), #{deja.size} déjà là, #{echecs.size} échec(s) sur #{territoires.size} territoires"
  exit(echecs.empty? ? 0 : 1)
end

# ── MODE intro-offers : lecture seule des offres d'introduction et des prix ──
#    Dates, type, durée et prix FRA de chaque offre d'introduction, prix courant
#    de chaque abonnement en France, et versions de l'app. Aucune écriture.
if MODE == "intro-offers"
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      pid = s.dig("attributes", "productId")
      puts "
=== #{pid} (#{s["id"]}) état=#{s.dig("attributes", "state")} période=#{s.dig("attributes", "subscriptionPeriod")}"
      code, pr = req(:get, "/v1/subscriptions/#{s["id"]}/prices?filter[territory]=FRA&include=subscriptionPricePoint&limit=50")
      if code == 200
        pts = (pr["included"] || []).to_h { |i| [i["id"], i.dig("attributes", "customerPrice")] }
        pr["data"].each do |p|
          ppid = p.dig("relationships", "subscriptionPricePoint", "data", "id")
          puts "  prix FRA : #{pts[ppid]} € dès #{p.dig("attributes", "startDate") || "toujours"} (preserved=#{p.dig("attributes", "preserved")})"
        end
      else
        puts "  prix : HTTP #{code}"
      end
      # Paginé : 175 territoires par offre dépassent vite la page de 200.
      lignes = []
      pts = {}
      url = "/v1/subscriptions/#{s["id"]}/introductoryOffers?include=subscriptionPricePoint,territory&limit=200"
      while url
        code, io = req(:get, url)
        break puts("  offres d'intro : HTTP #{code}") unless code == 200
        lignes.concat(io["data"])
        (io["included"] || []).select { |i| i["type"] == "subscriptionPricePoints" }.each { |i| pts[i["id"]] = i.dig("attributes", "customerPrice") }
        url = io.dig("links", "next")
      end
      groupes = Hash.new { |h, k| h[k] = [] }
      lignes.each do |o|
        a = o["attributes"]
        terr = o.dig("relationships", "territory", "data", "id")
        ppid = o.dig("relationships", "subscriptionPricePoint", "data", "id")
        cle = [a["offerMode"], a["duration"], a["numberOfPeriods"], a["startDate"], a["endDate"]]
        groupes[cle] << terr
        puts "  FRA : #{a["offerMode"]} #{a["duration"]} x#{a["numberOfPeriods"]} du #{a["startDate"] || "-"} au #{a["endDate"] || "-"} prix=#{pts[ppid] || "-"}" if terr == "FRA"
      end
      groupes.each { |k, t| puts "  offre #{k.inspect} -> #{t.size} territoire(s)" }
      puts "  aucune offre d'introduction" if groupes.empty?
    end
  end
  puts "
=== Versions de l'app"
  get_all("/v1/apps/#{app_id}/appStoreVersions?limit=10").each do |v|
    a = v["attributes"]
    puts "  #{a["versionString"]} #{a["appStoreState"]} #{a["releaseType"]} créée=#{a["createdDate"]}"
  end
  exit 0
end

# ── MODE accessibility : étiquette accessibilité de la fiche App Store ──────
#    (Accessibility Nutrition Labels, iPhone.) Crée ou met à jour le brouillon,
#    SANS le publier : l'étiquette ne doit décrire que ce que la version EN
#    LIGNE sait faire. Options : PUBLISH=1 publie le brouillon (une fois la
#    version accessible sortie, et la liste validée par Arthur) ;
#    VOICE_CONTROL=1 coche Contrôle vocal (après un essai sur appareil) ;
#    SANS_COULEUR=1 coche « Différencier sans couleur » (seulement quand
#    aucun statut de l'app ne tient plus à la seule couleur : au 9 oct. 2026,
#    seule la légende de Progrès le gère).
#    Restent à false : interface sombre (l'app force le mode clair), sous-titres
#    et audiodescription (l'app n'a aucune vidéo).
if MODE == "accessibility"
  declaration = {
    "supportsVoiceover" => true,
    "supportsVoiceControl" => ENV["VOICE_CONTROL"] == "1",
    "supportsLargerText" => true,
    "supportsDarkInterface" => false,
    "supportsDifferentiateWithoutColorAlone" => ENV["SANS_COULEUR"] == "1",
    "supportsSufficientContrast" => true,
    "supportsReducedMotion" => true,
    "supportsCaptions" => false,
    "supportsAudioDescriptions" => false,
  }
  decrire = lambda do |d|
    a = d["attributes"] || {}
    coches = a.select { |k, v| k.start_with?("supports") && v }.keys.map { |k| k.sub("supports", "") }
    puts "  #{d['id']} #{a['deviceFamily']} #{a['state']} : #{coches.empty? ? '(rien)' : coches.join(', ')}"
  end

  puts "Déclarations existantes :"
  existantes = get_all("/v1/apps/#{app_id}/accessibilityDeclarations")
  existantes.each(&decrire)
  puts "  (aucune)" if existantes.empty?

  brouillon = existantes.find do |d|
    d.dig("attributes", "deviceFamily") == "IPHONE" && d.dig("attributes", "state") == "DRAFT"
  end
  if brouillon
    ok, resp = write("mise à jour du brouillon iPhone", :patch, "/v1/accessibilityDeclarations/#{brouillon['id']}",
                     { data: { type: "accessibilityDeclarations", id: brouillon["id"], attributes: declaration } })
  else
    ok, resp = write("création du brouillon iPhone", :post, "/v1/accessibilityDeclarations",
                     { data: { type: "accessibilityDeclarations",
                               attributes: declaration.merge("deviceFamily" => "IPHONE"),
                               relationships: { app: { data: { type: "apps", id: app_id } } } } })
  end
  exit 1 unless ok
  id = resp.dig("data", "id")

  if ENV["PUBLISH"] == "1"
    ok, = write("publication de l'étiquette", :patch, "/v1/accessibilityDeclarations/#{id}",
                { data: { type: "accessibilityDeclarations", id: id, attributes: { publish: true } } })
    exit 1 unless ok
  else
    puts "Brouillon prêt, NON publié. Relancer avec options PUBLISH=1 quand la version accessible est en ligne."
  end

  puts "État final :"
  get_all("/v1/apps/#{app_id}/accessibilityDeclarations").each(&decrire)
  exit 0
end

# ── MODE age-rating : classification d'âge de la fiche (lecture ; APPLY=1 règle) ──
#    Décision du 9 octobre 2026 : Kiwio est réservé aux 16 ans et plus (CGU,
#    politique de confidentialité, molette du questionnaire). Lecture seule par
#    défaut ; avec OPTIONS « APPLY=1 », la déclaration de chaque fiche encore
#    modifiable reçoit ageRatingOverrideV2 = SIXTEEN_PLUS (AGE_RATING_OVERRIDE
#    pour une autre valeur), healthOrWellnessTopics = true et le lien des CGU.
#    Une fiche déjà publiée ne se modifie pas : c'est celle de la prochaine
#    version qui porte le changement.
if MODE == "age-rating"
  cible = ENV["AGE_RATING_OVERRIDE"].to_s.strip
  cible = "SIXTEEN_PLUS" if cible.empty?
  get_all("/v1/apps/#{app_id}/appInfos").each do |info|
    etat = info.dig("attributes", "state") || info.dig("attributes", "appStoreState")
    code, decl = req(:get, "/v1/appInfos/#{info["id"]}/ageRatingDeclaration")
    unless code == 200
      puts "appInfo #{info["id"]} (#{etat}) : déclaration illisible -> HTTP #{code}"
      puts(decl.is_a?(String) ? decl : JSON.pretty_generate(decl)) if decl
      next
    end
    attrs = decl.dig("data", "attributes") || {}
    puts "appInfo #{info["id"]} (#{etat}) : note affichée #{info.dig("attributes", "appStoreAgeRating")}, " \
         "override #{attrs["ageRatingOverrideV2"] || attrs["ageRatingOverride"] || "aucun"}, " \
         "santé/bien-être #{attrs["healthOrWellnessTopics"].inspect}"
    puts JSON.pretty_generate(attrs)
    next unless ENV["APPLY"] == "1"
    # Kiwio 2.1.0 utilise uniquement le partage système iOS. Aucun fil social.
    # Cette correction n'écrit que la réponse manquante de la fiche ciblée.
    if ENV["SOCIAL_MEDIA_ONLY"] == "1"
      next unless info["id"] == ENV.fetch("APP_INFO_ID")
      abort_with("classification", 0, "fiche non modifiable") unless etat == "PREPARE_FOR_SUBMISSION"
      unless attrs["userGeneratedContent"] == false && attrs["messagingAndChat"] == false
        abort_with("classification", 0, "capacités à revalider")
      end
      next if attrs["socialMedia"] == false
      abort_with("classification", 0, "réponse déjà renseignée") unless attrs["socialMedia"].nil?
      id = decl.fetch("data").fetch("id")
      ok, retour = write("fonctionnalités de réseau social absentes", :patch,
        "/v1/ageRatingDeclarations/#{id}",
        { data: { type: "ageRatingDeclarations", id: id, attributes: { socialMedia: false } } })
      exit 1 unless ok && retour.dig("data", "attributes", "socialMedia") == false
      next
    end
    if %w[READY_FOR_DISTRIBUTION READY_FOR_SALE ACCEPTED].include?(etat)
      puts "  fiche publiée : non modifiable, on passe"
      next
    end
    write("classification #{cible} (appInfo #{info["id"]})", :patch,
      "/v1/ageRatingDeclarations/#{decl.dig("data", "id")}",
      { data: { type: "ageRatingDeclarations", id: decl.dig("data", "id"),
                attributes: { ageRatingOverrideV2: cible,
                              healthOrWellnessTopics: true,
                              developerAgeRatingInfoUrl: "https://delicieuxvernet.github.io/kiwio/cgu.html" } } })
  end
  exit 0
end

# ── MODE app-audit : état de préparation à la soumission App Store ──────────
# ── MODE fix-subs : corrige la config des abonnements (défauts deep-audit) ──
#    1) reviewNote : App Review y cherche le chemin de l'achat dans l'app —
#       vide sur les 3 abos, en cause directe dans le refus 2.1(b).
#    2) libellés : espaces parasites en début/fin.
#    3) tente ensuite la re-soumission : modifier l'abonnement lui-même crée
#       une « pending version », ce que le re-upload de screenshot ne faisait pas.
if MODE == "fix-subs"
  note = <<~NOTE.strip
    HOW TO REACH THIS SUBSCRIPTION IN THE APP (demo account: audit-b@test.com)
    1. Launch the app and sign in with the demo account.
    2. Open the "Bilan" tab (first tab).
    3. Tap the "Kiwio Premium" card shown on that screen — the paywall opens.
       (Alternative path: profile icon at the TOP-RIGHT of the Bilan tab >
       "Passer a Premium".)
    The paywall lists the Kiwio Premium subscriptions with their name, duration
    and price, and has "Restaurer mes achats" plus links to the Terms of Use
    (EULA) and Privacy Policy. The app has NO "Profil" tab.
  NOTE

  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      sid = s["id"]
      pid = s.dig("attributes", "productId")
      nom = s.dig("attributes", "name").to_s

      write("note de review + libellé (#{pid})", :patch, "/v1/subscriptions/#{sid}",
        { data: { type: "subscriptions", id: sid,
                  attributes: { name: nom.strip, reviewNote: note } } })

      get_all("/v1/subscriptions/#{sid}/subscriptionLocalizations?limit=50").each do |l|
        ln = l.dig("attributes", "name").to_s
        next if ln == ln.strip
        write("nom d'affichage sans espace parasite (#{pid}/#{l.dig("attributes", "locale")})",
          :patch, "/v1/subscriptionLocalizations/#{l["id"]}",
          { data: { type: "subscriptionLocalizations", id: l["id"],
                    attributes: { name: ln.strip } } })
      end
    end
  end

  # La modification a-t-elle rouvert une version soumissible ?
  puts "\n--- tentative de re-soumission des abonnements ---"
  soumis = []
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      next unless s.dig("attributes", "state") == "READY_TO_SUBMIT"
      pid = s.dig("attributes", "productId")
      okc, = write("soumission abonnement #{pid}", :post, "/v1/subscriptionSubmissions",
        { data: { type: "subscriptionSubmissions",
                  relationships: { subscription: { data: { type: "subscriptions", id: s["id"] } } } } })
      soumis << pid if okc
    end
  end
  puts "\nAbonnements soumis : #{soumis.empty? ? "AUCUN — le bouton Resubmit de l'UI reste nécessaire" : soumis.join(", ")}"
  exit 0
end

# ── MODE deep-audit : diagnostic COMPLET de la config abonnements ──────────
#    Couvre ce que `audit` ne montre pas : note de review par abo, partage
#    familial, accords (Paid Apps), disponibilité de l'app, cohérence des
#    localisations, propreté des libellés. Lecture seule.
if MODE == "deep-audit"
  problemes = []
  infos = []

  # 1) Accords (Paid Apps) — cause n°1 d'un paywall vide chez le reviewer.
  ["/v1/agreements?limit=50", "/v1/paidApplicationsAgreements?limit=50"].each do |path|
    code, resp = req(:get, path)
    infos << "accords #{path} -> HTTP #{code} #{code == 200 ? JSON.generate(resp["data"]).slice(0, 400) : resp.dig("errors", 0, "detail")}"
  end

  # 2) App : territoires de vente + infos de fiche
  code, av = req(:get, "/v1/apps/#{app_id}/appAvailabilityV2")
  infos << "appAvailabilityV2 -> HTTP #{code}"
  code, ai = req(:get, "/v1/apps/#{app_id}?fields[apps]=name,bundleId,primaryLocale,contentRightsDeclaration")
  if code == 200
    a = ai["data"]["attributes"]
    infos << "app: #{a["name"]} | primaryLocale=#{a["primaryLocale"]} | contentRights=#{a["contentRightsDeclaration"].inspect}"
    @primary_locale = a["primaryLocale"]
  end

  # 3) Groupe d'abonnements + ses localisations
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    glocs = get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptionGroupLocalizations?limit=50")
    locales = glocs.map { |l| l.dig("attributes", "locale") }
    infos << "groupe « #{g.dig("attributes", "referenceName")} » : localisations = #{locales.join(", ")}"
    if @primary_locale && !locales.include?(@primary_locale)
      problemes << "Groupe d'abonnements : AUCUNE localisation pour la langue principale de l'app (#{@primary_locale}) — présentes : #{locales.join(", ")}"
    end
    glocs.each do |l|
      nom = l.dig("attributes", "name").to_s
      problemes << "Groupe : nom « #{nom} » a un espace en trop en début/fin" if nom != nom.strip
    end

    # 4) Chaque abonnement, en détail
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      sid = s["id"]
      code, full = req(:get, "/v1/subscriptions/#{sid}?fields[subscriptions]=name,productId,state,subscriptionPeriod,familySharable,reviewNote,groupLevel")
      at = code == 200 ? full["data"]["attributes"] : s["attributes"]
      pid = at["productId"]

      infos << "#{pid} : state=#{at["state"]} période=#{at["subscriptionPeriod"]} niveau=#{at["groupLevel"]} familySharable=#{at["familySharable"].inspect} reviewNote=#{at["reviewNote"].to_s.empty? ? "VIDE" : "présente"}"

      problemes << "#{pid} : nom « #{at["name"]} » a un espace en trop en début/fin" if at["name"].to_s != at["name"].to_s.strip
      problemes << "#{pid} : aucune note de review (App Review lit ce champ pour trouver l'achat dans l'app)" if at["reviewNote"].to_s.strip.empty?

      slocs = get_all("/v1/subscriptions/#{sid}/subscriptionLocalizations?limit=50")
      slocales = slocs.map { |l| l.dig("attributes", "locale") }
      if @primary_locale && !slocales.include?(@primary_locale)
        problemes << "#{pid} : aucune localisation pour la langue principale (#{@primary_locale}) — présentes : #{slocales.join(", ")}"
      end
      slocs.each do |l|
        n = l.dig("attributes", "name").to_s
        d = l.dig("attributes", "description").to_s
        problemes << "#{pid} (#{l.dig("attributes", "locale")}) : nom d'affichage « #{n} » a un espace en trop" if n != n.strip
        problemes << "#{pid} (#{l.dig("attributes", "locale")}) : description vide" if d.strip.empty?
      end

      code, shot = req(:get, "/v1/subscriptions/#{sid}/appStoreReviewScreenshot")
      if code != 200 || shot["data"].nil?
        problemes << "#{pid} : AUCUNE capture d'écran de review (obligatoire)"
      elsif shot.dig("data", "attributes", "assetDeliveryState", "state") != "COMPLETE"
        problemes << "#{pid} : capture de review non finalisée (#{shot.dig("data", "attributes", "assetDeliveryState", "state")})"
      end

      offers = get_all("/v1/subscriptions/#{sid}/introductoryOffers?limit=50")
      infos << "#{pid} : #{offers.size} offre(s) d'introduction"

      # Territoires : passer par la ressource subscriptionAvailabilities (le
      # paramètre `include` sur subscriptionAvailability répond 400).
      code, avail = req(:get, "/v1/subscriptions/#{sid}/subscriptionAvailability")
      if code == 200 && avail["data"]
        n = get_all("/v1/subscriptionAvailabilities/#{avail.dig("data", "id")}/availableTerritories?limit=200&fields[territories]=currency").size
        infos << "#{pid} : #{n} territoire(s)"
        problemes << "#{pid} : disponible dans #{n} territoire(s) seulement" if n < 100
      else
        problemes << "#{pid} : aucune disponibilité configurée (HTTP #{code})"
      end
    end
  end

  puts "\n===== INFOS ====="
  infos.each { |i| puts "  · #{i}" }
  puts "\n===== POINTS À CORRIGER (#{problemes.size}) ====="
  if problemes.empty?
    puts "  Aucun défaut détecté par l'API sur la config des abonnements."
  else
    problemes.each { |p| puts "  ⚠️  #{p}" }
  end
  exit 0
end

if MODE == "app-audit"
  report = { appId: app_id }

  code, v = req(:get, "/v1/apps/#{app_id}/appStoreVersions?limit=5&fields[appStoreVersions]=versionString,appStoreState,platform,createdDate,releaseType")
  report[:versions] = code == 200 ? v["data"].map { |x| x["attributes"].merge("id" => x["id"]) } : { error: code, body: v }

  code, b = req(:get, "/v1/builds?filter[app]=#{app_id}&sort=-uploadedDate&limit=5&fields[builds]=version,processingState,expired,uploadedDate")
  report[:builds] = code == 200 ? b["data"].map { |x| x["attributes"] } : { error: code, body: b }

  if report[:versions].is_a?(Array)
    report[:versions].each do |ver|
      vid = ver["id"]
      code, rd = req(:get, "/v1/appStoreVersions/#{vid}/appStoreReviewDetail")
      ver["reviewDetail"] = code == 200 && rd["data"] ? "présent" : "absent (HTTP #{code})"
      # Pièces jointes App Review (la vidéo sandbox) : les notes en parlent, on
      # vérifie donc qu'elle est bien là avant d'envoyer.
      if code == 200 && rd["data"]
        acode, att = req(:get, "/v1/appStoreReviewDetails/#{rd["data"]["id"]}/appStoreReviewAttachments?limit=20")
        ver["reviewAttachments"] = acode == 200 ? att["data"].map { |a|
          "#{a.dig("attributes", "fileName")} (#{a.dig("attributes", "fileSize")} o, #{a.dig("attributes", "assetDeliveryState", "state")})"
        } : "HTTP #{acode}"
      end

      code, bld = req(:get, "/v1/appStoreVersions/#{vid}/build?fields[builds]=version,processingState")
      ver["buildAttached"] = code == 200 && bld["data"] ? bld["data"]["attributes"] : "aucun (HTTP #{code})"

      locs = get_all("/v1/appStoreVersions/#{vid}/appStoreVersionLocalizations?limit=10")
      ver["localizations"] = locs.map do |l|
        entry = { locale: l.dig("attributes", "locale"),
                  hasDescription: !l.dig("attributes", "description").to_s.empty?,
                  hasKeywords: !l.dig("attributes", "keywords").to_s.empty? }
        # Textes complets pour la version la plus récente seulement : c'est la
        # fiche qu'on relit avant de soumettre (onglets renommés, etc.).
        if ver.equal?(report[:versions].first)
          %w[description keywords promotionalText whatsNew supportUrl marketingUrl].each do |k|
            entry[k.to_sym] = l.dig("attributes", k)
          end
        end
        sets = get_all("/v1/appStoreVersionLocalizations/#{l["id"]}/appScreenshotSets?limit=20")
        entry[:screenshotSets] = sets.map do |s|
          shots = get_all("/v1/appScreenshotSets/#{s["id"]}/appScreenshots?limit=20")
          { displayType: s.dig("attributes", "screenshotDisplayType"), count: shots.size }
        end
        entry
      end
    end
  end

  # Questionnaire confidentialité (App Privacy) : le chemin exact n'est pas
  # documenté — on sonde les candidats plausibles et on rapporte lequel répond.
  report[:privacyProbes] = {}
  ["/v1/apps/#{app_id}/dataUsages?limit=5",
   "/v1/apps/#{app_id}/appDataUsages?limit=5",
   "/v1/appDataUsages?filter[app]=#{app_id}&limit=5",
   "/v1/apps/#{app_id}/appDataUsageCategories?limit=5",
   "/v1/appDataUsageCategories?limit=5"].each do |path|
    code, resp = req(:get, path)
    report[:privacyProbes][path] =
      if code == 200
        { count: resp["data"].is_a?(Array) ? resp["data"].size : 1,
          sample: resp["data"].is_a?(Array) ? resp["data"].first(2) : resp["data"] }
      else
        "HTTP #{code} #{resp.is_a?(Hash) ? resp.dig("errors", 0, "detail") : resp.to_s[0, 120]}"
      end
  end

  # Soumissions de review (pour diagnostiquer un refus / une soumission bloquée) :
  # quel submission détient la version + les abonnements, et dans quel état.
  report[:reviewSubmissions] = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50").map do |s|
    a = s["attributes"]
    items = get_all("/v1/reviewSubmissions/#{s["id"]}/items?limit=50")
    kinds = items.map do |it|
      rel = it["relationships"] || {}
      k = rel.keys.find { |key| rel[key].is_a?(Hash) && rel[key]["data"] }
      k ? "#{k}:#{rel[k]["data"]["id"]}" :
        "relations=#{rel.keys.join(",")};state=#{it.dig("attributes", "state") || "?"}"
    end
    { id: s["id"], state: a["state"], submitted: a["submitted"],
      submittedDate: a["submittedDate"], platform: a["platform"],
      itemsCount: items.size, items: kinds }
  end

  puts "\n===== APP AUDIT ====="
  puts JSON.pretty_generate(report)
  exit 0
end

# ── MODE apply-app : infos review + rattache le dernier build à la v1.0 ─────
if MODE == "apply-app"
  version_id, vattrs = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable (1.0) trouvée") unless version_id
  puts "Version éditable : #{vattrs["versionString"]} état=#{vattrs["appStoreState"]} (#{version_id})"

  # Mode de mise en ligne. MANUAL par défaut (Arthur déclenche la sortie).
  # RELEASE_TYPE=AFTER_APPROVAL : l'app part en ligne dès l'accord d'Apple —
  # choisi pour la 1.0.1 (18 août) pour qu'Arthur n'ait pas à guetter la nuit.
  release_type = ENV["RELEASE_TYPE"].to_s.empty? ? "MANUAL" : ENV["RELEASE_TYPE"]
  write("mise en ligne : releaseType=#{release_type}", :patch, "/v1/appStoreVersions/#{version_id}",
    { data: { type: "appStoreVersions", id: version_id, attributes: { releaseType: release_type } } })

  # Infos App Review : contact + compte démo. ⚠️ audit-b UNIQUEMENT : c'est le
  # seul compte test avec une row auth.users côté Supabase Auth (le chemin
  # d'auth iOS) — audit-a/c sont Clerk-only et NE PEUVENT PAS se connecter
  # dans l'app (cause racine du refus 2.1(b) du 20 juillet 2026).
  code, rd = req(:get, "/v1/appStoreVersions/#{version_id}/appStoreReviewDetail")
  review_attrs = {
    contactFirstName: "Arthur",
    contactLastName: "Vernet",
    contactEmail: "kiwio.info@gmail.com",
    contactPhone: ENV["REVIEW_CONTACT_PHONE"].to_s,
    demoAccountName: "audit-b@test.com",
    demoAccountPassword: ENV["DEMO_ACCOUNT_PASSWORD"].to_s,
    demoAccountRequired: true,
    # Mêmes notes longues (EN) que fix-meta — une seule source de vérité :
    # le reviewer est anglophone et le refus 2.1(b) venait en partie de notes
    # imprécises. Ne JAMAIS reposer une version courte qui écrase celle-ci.
    notes: <<~NOTES.strip,
      Kiwio is a French nutrition app. Demo account: audit-b@test.com

      NAVIGATION: five tabs at the bottom -
      Journal, Progres, Plan, Complements, Reglages (= Settings). There is no
      "Profil" tab: the profile and every account setting live in the Reglages
      tab (last tab).

      HOW TO FIND THE IN-APP PURCHASES (2.1(b))
      Open Reglages (last tab) and scroll past Journal alimentaire. Tap the
      Kiwio Premium card, then Passer a Premium to view the subscriptions.
      If no assessment has been completed, open Abonnement in Reglages
      and tap Decouvrir Kiwio Premium.
      The paywall displays the auto-renewable subscriptions of group Kiwio
      Premium with their names, durations and prices: Annual (30 EUR) and
      Weekly (0.99 EUR). Both subscriptions are already approved and on sale;
      this submission contains the app version only. The Monthly subscription
      is not displayed in the app.

      NEW IN 2.1.1
      - Bug fix: after the first logged meal, the in-app tutorial could leave the screen blurred and unresponsive. Fixed.
      - Adding a meal photo no longer freezes the screen, and an unreadable photo now shows a message.
      - Lighter Journal scrolling, and a fix for ticking a supplement in the daily ritual.

      NEW IN 2.1.0
      Open Journal to log a meal by voice, photo, text, search or barcode.
      Tap "Bilan du jour" to expand the nutrient and activity breakdown.
      For eligible profiles, a meal idea appears before the current meal
      has been logged. The suggestion is selected on device and does not
      log any food automatically. It provides general wellness information.
      Progres compares two seven-day periods. Plan can save a recipe locally.
      Complements > Mon rituel lets users track their existing choices and
      optionally set a local reminder. Les marques opens a common catalogue
      with direct, non-affiliate links to physical products. No user profile
      or meal data is added to these links. Product images are illustrative.

      HEALTHKIT (2.5.1): Apple Health is read-only. Path: Reglages tab >
      "Apple Sante" row (section "Compte") > "Apple Sante" card (imports
      weight, steps and sleep). The Journal tab also reads active energy
      (kcal), shown as "kcal depensees" in the calories card.

      A screen recording captured on a physical iPhone was provided with
      version 1.0 (approved): Home Screen, sign-in with the demo account, core
      features, paywall and a successful sandbox purchase. The purchase flow
      is unchanged in this update apart from the comparison card shown first,
      and both subscriptions are already approved.

      Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
      Privacy Policy: https://delicieuxvernet.github.io/kiwio/confidentialite.html
      (Both are also tappable at the bottom of the paywall in-app. The EULA
      link is also included in the App Description, per 3.1.2(c).)
    NOTES
  }
  review_attrs.delete(:contactPhone) if review_attrs[:contactPhone].empty?
  review_attrs.delete(:demoAccountPassword) if review_attrs[:demoAccountPassword].empty?

  if ENV["FICHE_221"] == "1010"
    review_attrs[:notes] = review_attrs[:notes].sub(/NEW IN 2\.1\.1.*?(?=HEALTHKIT)/m, <<~NOTES)
      NEW IN 2.2.1
      The new app icon shows a kiwi bird pecking at a kiwi fruit. The same
      artwork is used on the launch, sign-up, questionnaire, Premium and
      loading screens, and in the widgets. The contact email was updated.
      There are no changes to purchases or the demo account.

      REVIEW STEPS
      In Journal, tap the microphone, dictate a meal in French and stop.
      Review or edit the text before sending it for analysis. On the result
      screen you can add a missing item, change quantities or review the text.
      The Journal search also lets you adjust portions before saving.
      In Plan, tap "Pourquoi ce repas ?" below the meal to see the rationale.
      In Complements, suggestions from the assessment precede "Mon rituel".
      The brand guide contains direct, non-affiliate links to physical goods.
      Widget instructions are in Reglages > Widgets. Adding one is optional.
      These features provide wellness information, not medical advice.

    NOTES
  end
  if code == 200 && rd["data"]
    detail_id = rd["data"]["id"]
    write("mise à jour des infos review", :patch, "/v1/appStoreReviewDetails/#{detail_id}",
      { data: { type: "appStoreReviewDetails", id: detail_id, attributes: review_attrs } })
  else
    write("création des infos review", :post, "/v1/appStoreReviewDetails",
      { data: { type: "appStoreReviewDetails", attributes: review_attrs,
                relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version_id } } } } })
  end

  # Une soumission ciblée ne doit jamais prendre le build d'une autre livraison.
  numero = ENV["BUILD"].to_s
  abort_with("build", 0, "numéro invalide") unless numero.empty? || numero.match?(/\A[0-9]+\z/)
  filtre = numero.empty? ? "" : "&filter[version]=#{numero}"
  code, b = req(:get, "/v1/builds?filter[app]=#{app_id}&filter[processingState]=VALID#{filtre}&sort=-uploadedDate&limit=1")
  if code == 200 && b["data"]&.any?
    build = b["data"][0]
    abort_with("build", 0, "build inattendu") unless numero.empty? || build.dig("attributes", "version") == numero
    puts "Build VALID : ##{build.dig("attributes", "version")}"
    ok, = write("rattachement du build ##{build.dig("attributes", "version")}", :patch,
      "/v1/appStoreVersions/#{version_id}/relationships/build",
      { data: { type: "builds", id: build["id"] } })
    exit 1 unless ok
  else
    abort_with("build", code, "Aucun build VALID trouvé")
  end

  code, rd = req(:get, "/v1/appStoreVersions/#{version_id}/appStoreReviewDetail")
  abort_with("review", code, "informations manquantes") unless code == 200 && rd["data"]
  puts "Informations de vérification présentes."
  exit 0
end

# ── MODE attach-video : joint la vidéo sandbox aux infos App Review ─────────
# Apple exige à la resoumission un screen recording (Home Screen → login démo →
# paywall → achat sandbox réussi). VIDEO_PATH = fichier téléchargé par le
# workflow depuis une release GitHub privée. Même patron d'upload que les
# screenshots : réservation → PUT des chunks → commit MD5.
if MODE == "attach-video"
  video_path = ENV["VIDEO_PATH"].to_s
  abort_with("attach-video", 0, "VIDEO_PATH manquant ou introuvable : #{video_path}") unless File.exist?(video_path)

  version_id, vattrs = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable (1.0) trouvée") unless version_id
  puts "Version : #{vattrs["versionString"]} état=#{vattrs["appStoreState"]} (#{version_id})"

  code, rd = req(:get, "/v1/appStoreVersions/#{version_id}/appStoreReviewDetail")
  abort_with("appStoreReviewDetail", code, rd) unless code == 200 && rd["data"]
  detail_id = rd["data"]["id"]

  # Pièces jointes existantes : on les remplace (une seule vidéo de référence).
  code, existing = req(:get, "/v1/appStoreReviewDetails/#{detail_id}/appStoreReviewAttachments?limit=50")
  if code == 200
    (existing["data"] || []).each do |att|
      write("suppression ancienne pièce jointe #{att.dig("attributes", "fileName")}",
        :delete, "/v1/appStoreReviewAttachments/#{att["id"]}", nil)
    end
  end

  bytes = File.binread(video_path)
  ok, resp = write("réservation pièce jointe (#{bytes.bytesize} o)", :post, "/v1/appStoreReviewAttachments",
    { data: { type: "appStoreReviewAttachments",
              attributes: { fileName: File.basename(video_path), fileSize: bytes.bytesize },
              relationships: { appStoreReviewDetail: { data: { type: "appStoreReviewDetails", id: detail_id } } } } })
  exit 1 unless ok

  att_id = resp["data"]["id"]
  (resp["data"]["attributes"]["uploadOperations"] || []).each_with_index do |op, i|
    uri = URI(op["url"])
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    put = Net::HTTP::Put.new(uri)
    (op["requestHeaders"] || []).each { |h| put[h["name"]] = h["value"] }
    put.body = bytes[op["offset"], op["length"]]
    res = http.request(put)
    unless (200..299).cover?(res.code.to_i)
      puts "  ÉCHEC upload chunk #{i + 1} -> HTTP #{res.code} #{res.body.to_s[0, 300]}"
      exit 1
    end
    puts "  chunk #{i + 1} : OK (#{op["length"]} o)"
  end

  ok, = write("commit pièce jointe", :patch, "/v1/appStoreReviewAttachments/#{att_id}",
    { data: { type: "appStoreReviewAttachments", id: att_id,
              attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) } } })
  exit 1 unless ok

  code, check = req(:get, "/v1/appStoreReviewDetails/#{detail_id}/appStoreReviewAttachments?limit=50")
  puts "\n===== PIÈCES JOINTES APP REVIEW ====="
  puts JSON.pretty_generate(code == 200 ? check["data"].map { |a| a["attributes"] } : check)
  exit 0
end

# ── MODE cancel-submission : retire une soumission de la file de review ─────
# Incident du 3 août : apply-app (re-rattachement de build) ÉJECTE la version
# du brouillon assemblé et le vide en cascade ; le mode submit a alors envoyé
# une soumission version-seule (le schéma exact du refus 2.1(b) du 24/07).
# Ce mode annule proprement une soumission envoyée par erreur (l'UI appelle ça
# « Remove from review »). SUBMISSION_ID requis.
if MODE == "cancel-submission"
  sub_id = ENV["SUBMISSION_ID"].to_s
  abort_with("cancel-submission", 0, "SUBMISSION_ID manquant") if sub_id.empty?
  code, before = req(:get, "/v1/reviewSubmissions/#{sub_id}")
  abort_with("reviewSubmissions", code, before) unless code == 200
  puts "Soumission #{sub_id} : état=#{before.dig("data", "attributes", "state")}"
  ok, = write("annulation de la soumission", :patch, "/v1/reviewSubmissions/#{sub_id}",
    { data: { type: "reviewSubmissions", id: sub_id, attributes: { canceled: true } } })
  exit 1 unless ok
  code, after = req(:get, "/v1/reviewSubmissions/#{sub_id}")
  puts "État après : #{code == 200 ? after.dig("data", "attributes", "state") : "HTTP #{code}"}"
  exit 0
end

# ── MODE stage-version : remet la version dans un brouillon SANS envoyer ────
# Après l'annulation du 3 août, le dossier doit être ré-assemblé. L'API sait
# ajouter la VERSION à un brouillon (les abonnements, eux, ne passent que par
# l'UI pour une première soumission). Ce mode s'arrête là — AUCUN envoi, AUCUN
# rattachement de build (leçon : apply-app vide le dossier).
if MODE == "stage-version"
  version_id, vattrs = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable (1.0) trouvée") unless version_id
  puts "Version : #{vattrs["versionString"]} état=#{vattrs["appStoreState"]} (#{version_id})"

  subs_list = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
  draft = subs_list.find { |s| s.dig("attributes", "state") == "READY_FOR_REVIEW" }
  if draft
    puts "Brouillon réutilisé : #{draft["id"]}"
  else
    ok, resp = write("création du brouillon", :post, "/v1/reviewSubmissions",
      { data: { type: "reviewSubmissions",
                attributes: { platform: "IOS" },
                relationships: { app: { data: { type: "apps", id: app_id } } } } })
    exit 1 unless ok
    draft = resp["data"]
  end

  ok, = write("ajout de la version au brouillon", :post, "/v1/reviewSubmissionItems",
    { data: { type: "reviewSubmissionItems",
              relationships: {
                reviewSubmission: { data: { type: "reviewSubmissions", id: draft["id"] } },
                appStoreVersion: { data: { type: "appStoreVersions", id: version_id } } } } })
  puts "(la version était peut-être déjà dans un dossier)" unless ok

  items = get_all("/v1/reviewSubmissions/#{draft["id"]}/items?limit=50")
  puts "\nBrouillon #{draft["id"]} : #{items.size} élément(s)."
  puts "PROCHAINE ÉTAPE (UI, unique impossible par API) : ajouter les abonnements Hebdo + Annuel au dossier."
  exit 0
end

# ── MODE set-availability : rend l'app disponible dans tous les territoires ─
# Post-approbation du 7 août : « Cette app a été retirée de la vente » — la
# disponibilité de l'APP (distincte de celle des abonnements) n'avait jamais
# été configurée. POST /v2/appAvailabilities avec la liste complète des
# territoires (patron included + placeholders, comme appPriceSchedules).
if MODE == "set-availability"
  # Une appAvailability existe déjà (409 à la création) : on PATCHe donc les
  # territoryAvailabilities existantes une à une vers available=true.
  tas = get_all("/v2/appAvailabilities/#{app_id}/territoryAvailabilities?limit=200&include=territory")
  abort_with("territoryAvailabilities", 0, "liste vide") if tas.empty?
  deja = tas.count { |t| t.dig("attributes", "available") }
  puts "#{tas.size} territoires trouvés, #{deja} déjà disponibles"

  ok_n = 0
  ko = []
  tas.each do |ta|
    next if ta.dig("attributes", "available")
    code, resp = req(:patch, "/v2/territoryAvailabilities/#{ta["id"]}",
      { data: { type: "territoryAvailabilities", id: ta["id"], attributes: { available: true } } })
    if (200..299).cover?(code)
      ok_n += 1
    else
      ko << "#{ta["id"][0, 8]}… HTTP #{code} #{resp.dig("errors", 0, "detail").to_s[0, 80]}"
    end
  end
  puts "Activés : #{ok_n} · échecs : #{ko.size}"
  ko.first(5).each { |k| puts "  ÉCHEC #{k}" }

  check = get_all("/v2/appAvailabilities/#{app_id}/territoryAvailabilities?limit=200")
  dispo = check.count { |t| t.dig("attributes", "available") }
  puts "Territoires disponibles après écriture : #{dispo}/#{check.size}"
  exit dispo.positive? ? 0 : 1
end

# ── MODE send-submission : envoie UN dossier tel quel, par id ───────────────
# Outrepasse le garde-fou de complétude du mode submit — DÉCISION EXPLICITE du
# fondateur (4 août : « envoie en l'état », version seule, abonnements
# inattachables par API). SUBMISSION_ID requis.
if MODE == "send-submission"
  sub_id = ENV["SUBMISSION_ID"].to_s
  abort_with("send-submission", 0, "SUBMISSION_ID manquant") if sub_id.empty?
  code, before = req(:get, "/v1/reviewSubmissions/#{sub_id}")
  abort_with("reviewSubmissions", code, before) unless code == 200
  state = before.dig("data", "attributes", "state")
  items = get_all("/v1/reviewSubmissions/#{sub_id}/items?limit=50")
  puts "Dossier #{sub_id} : état=#{state}, #{items.size} élément(s)"
  abort_with("send-submission", 0, "état non envoyable : #{state}") unless state == "READY_FOR_REVIEW"
  ok, = write("ENVOI du dossier à Apple (submitted=true)", :patch, "/v1/reviewSubmissions/#{sub_id}",
    { data: { type: "reviewSubmissions", id: sub_id, attributes: { submitted: true } } })
  exit 1 unless ok
  code, after = req(:get, "/v1/reviewSubmissions/#{sub_id}")
  puts "État après : #{after.dig("data", "attributes", "state")} · soumis le #{after.dig("data", "attributes", "submittedDate")}"
  exit 0
end

# ── MODE stage-subs : tente d'attacher groupe + abonnements au dossier ──────
# Dernière voie API : créer une subscriptionGroupSubmission (l'objet que l'UI
# fabrique — item type 19 des dossiers observés), puis les subscriptionSubmissions.
# Sans envoi : l'état du brouillon est relu à la fin.
if MODE == "stage-subs"
  group = get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").first
  abort_with("subscriptionGroups", 0, "aucun groupe") unless group
  puts "Groupe : #{group.dig("attributes", "referenceName")} (#{group["id"]})"

  ok, resp = write("subscriptionGroupSubmission (groupe → dossier)", :post, "/v1/subscriptionGroupSubmissions",
    { data: { type: "subscriptionGroupSubmissions",
              relationships: { subscriptionGroup: { data: { type: "subscriptionGroups", id: group["id"] } } } } })
  puts "  → #{ok ? "créée" : "refusée"}"

  excluded = ENV["EXCLUDE_PRODUCTS"].to_s.split(",").map(&:strip)
  get_all("/v1/subscriptionGroups/#{group["id"]}/subscriptions?limit=50").each do |s|
    pid = s.dig("attributes", "productId")
    next if excluded.include?(pid)
    next unless %w[READY_TO_SUBMIT REJECTED DEVELOPER_ACTION_NEEDED].include?(s.dig("attributes", "state"))
    write("subscriptionSubmission #{pid}", :post, "/v1/subscriptionSubmissions",
      { data: { type: "subscriptionSubmissions",
                relationships: { subscription: { data: { type: "subscriptions", id: s["id"] } } } } })
  end

  get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
    .select { |s| s.dig("attributes", "state") == "READY_FOR_REVIEW" }
    .each do |s|
      items = get_all("/v1/reviewSubmissions/#{s["id"]}/items?limit=50")
      puts "Brouillon #{s["id"]} : #{items.size} élément(s)"
    end
  exit 0
end

# ── MODE trim-monthly : retire le Mensuel du brouillon de soumission ────────
# Le paywall (Annuel + shortPlan hebdo) n'affiche JAMAIS le Mensuel : un abo
# soumis mais introuvable dans l'app = refus 2.1(b). Le GET simple des items ne
# révèle pas leurs relations ; on sonde donc les liens de relation un par un
# (/relationships/<nom>) pour identifier l'item du Mensuel, puis on le DELETE.
if MODE == "trim-monthly"
  target_pid = ENV["TRIM_PRODUCT"].to_s.empty? ? "healthmap_monthly" : ENV["TRIM_PRODUCT"]

  # id ASC de l'abonnement visé
  target_sub_id = nil
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      target_sub_id = s["id"] if s.dig("attributes", "productId") == target_pid
    end
  end
  abort_with("subscriptions", 0, "#{target_pid} introuvable") unless target_sub_id
  puts "Abonnement visé : #{target_pid} → #{target_sub_id}"

  staged = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
    .select { |s| s.dig("attributes", "state") == "READY_FOR_REVIEW" }
    .map { |s| [s, get_all("/v1/reviewSubmissions/#{s["id"]}/items?limit=50")] }
    .find { |_, items| items.size.positive? }
  abort_with("reviewSubmissions", 0, "aucun brouillon avec items") unless staged
  submission, items = staged
  puts "Brouillon #{submission["id"]} : #{items.size} élément(s)"

  # L'id d'un reviewSubmissionItem est du base64 : "<submissionId>|<type>|<référence>".
  # Type observé 6 = version (réf numérique), 19 = groupe, 18 = abonnement — la
  # référence des abonnements est un UUID interne. On le corrèle aux UUID connus
  # de chaque abonnement (screenshot de review, availability, offres d'intro).
  require "base64"
  decoded = items.map do |item|
    raw = item["id"]
    raw_padded = raw + "=" * ((4 - raw.length % 4) % 4)
    plain = Base64.urlsafe_decode64(raw_padded) rescue (Base64.decode64(raw_padded) rescue "")
    parts = plain.split("|")
    puts "  · item #{item["id"][0, 24]}… → décodé : type=#{parts[1]} réf=#{parts[2]}"
    { item: item, type: parts[1], ref: parts[2] }
  end

  # UUID connus pour chaque abonnement du groupe
  sub_uuid_index = {}
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      pid = s.dig("attributes", "productId")
      uuids = []
      code, shot = req(:get, "/v1/subscriptions/#{s["id"]}/appStoreReviewScreenshot")
      uuids << shot.dig("data", "id") if code == 200 && shot["data"]
      code, av = req(:get, "/v1/subscriptions/#{s["id"]}/subscriptionAvailability")
      uuids << av.dig("data", "id") if code == 200 && av["data"]
      code, intro = req(:get, "/v1/subscriptions/#{s["id"]}/introductoryOffers?limit=200")
      (intro["data"] || []).each { |o| uuids << o["id"] } if code == 200
      uuids.compact.each { |u| sub_uuid_index[u] = pid }
      puts "  · #{pid} : #{uuids.compact.size} UUID connus"
    end
  end

  target_item = nil
  decoded.each do |d|
    pid = sub_uuid_index[d[:ref]]
    next unless pid
    puts "  ✓ item #{d[:item]["id"][0, 24]}… identifié = #{pid}"
    target_item = d[:item] if pid == target_pid
  end

  # 2e chance : la réf type 18 est probablement l'id d'une subscriptionSubmission
  # (créée quand l'abo est « ajouté pour vérification »). On la GET pour lire sa
  # relation subscription.
  if target_item.nil?
    decoded.select { |d| d[:type] == "18" }.each do |d|
      %W[/v1/subscriptionSubmissions/#{d[:ref]}?include=subscription
         /v1/subscriptionSubmissions/#{d[:ref]}/relationships/subscription
         /v1/subscriptionSubmissions/#{d[:ref]}].each do |path|
        code, body = req(:get, path)
        puts "  · sonde #{path[0, 60]}… → HTTP #{code}"
        next unless code == 200 && body["data"]
        data = body["data"]
        sub_id = if data.is_a?(Hash) && data["type"] == "subscriptions"
                   data["id"]
                 else
                   data.is_a?(Hash) && data.dig("relationships", "subscription", "data", "id") ||
                     (body["included"] || []).find { |i| i["type"] == "subscriptions" }&.dig("id")
                 end
        if sub_id
          puts "    → subscription #{sub_id}"
          target_item = d[:item] if sub_id == target_sub_id
        end
        break
      end
      break if target_item
    end
  end

  unless target_item
    puts "\n⛔ Item du #{target_pid} NON identifié — rien supprimé. Retrait à faire dans l'UI ASC."
    puts "   (Corrélation UUID insuffisante ; items type 18 : #{decoded.select { |d| d[:type] == "18" }.map { |d| d[:ref] }.join(", ")})"
    exit 1
  end

  ok, = write("suppression de l'item #{target_pid} du brouillon", :delete,
    "/v1/reviewSubmissionItems/#{target_item["id"]}", nil)
  exit 1 unless ok

  rest = get_all("/v1/reviewSubmissions/#{submission["id"]}/items?limit=50")
  puts "\n===== BROUILLON APRÈS RETRAIT ====="
  puts "#{rest.size} élément(s) restant(s) (attendu : version + groupe + hebdo + annuel = 4)"
  exit rest.size == 4 ? 0 : 1
end

# ── MODE new-version : crée la prochaine version App Store + ses notes ──────
# Une MISE À JOUR (1.0.1) se soumet seule : les abonnements déjà APPROVED n'ont
# pas à repasser en review (contrairement à la 1.0, cf. l'épisode des 4 refus).
# VERSION_STRING (défaut : la version en cours ci-dessous) · WHATS_NEW (défaut : les notes ci-dessous).
if MODE == "new-version"
  # Version 2.0.2 (12 oct. 2026) : offre de lancement Premium (17,99 € la
  # 1re année du 13 au 31 oct.), fiche réécrite pour vendre (dictée, données
  # scientifiques, bilan personnalisé). Ton et plan validés par Arthur le
  # 12 oct. 2026. VERSION_STRING / WHATS_NEW restent des surcharges possibles.
  # Version 2.0.3 (13 oct. 2026) : correctifs Premium, fiche de la 2.0.2 gardée.
  # Version 2.0.4 (18 oct. 2026) : récap du jour, bilan de la semaine (Premium),
  # chiffres et textes relus ; la fiche dit « récap » et liste le bilan.
  # Version 2.1.1 (24 déc. 2026) : écran figé du tutoriel, fiche de la 2.1.0 gardée.
  vs = ENV["VERSION_STRING"].to_s.empty? ? "2.1.1" : ENV["VERSION_STRING"]

  existing = get_all("/v1/apps/#{app_id}/appStoreVersions?limit=50")
    .find { |v| v.dig("attributes", "versionString") == vs }
  if existing
    version_id = existing["id"]
    puts "Version #{vs} déjà présente : #{version_id} (état=#{existing.dig("attributes", "appStoreState")})"
  else
    ok, resp = write("création de la version #{vs}", :post, "/v1/appStoreVersions",
      { data: { type: "appStoreVersions",
                attributes: { platform: "IOS", versionString: vs, releaseType: "MANUAL" },
                relationships: { app: { data: { type: "apps", id: app_id } } } } })
    exit 1 unless ok
    version_id = resp.dig("data", "id")
  end

  notes_fiche = <<~FICHE.strip
    Correctif important : après ton premier repas noté ou une photo, le tutoriel pouvait figer l'écran. C'est réglé, et si l'app était bloquée chez toi, elle repart dès l'ouverture. Ajouter la photo d'un repas est aussi plus rapide. Dans Compléments, cocher une prise met bien à jour ton rituel. Le défilement du Journal est aussi allégé.
  FICHE

  description_fiche = <<~FICHE.strip
    Dis ce que tu as mangé. Kiwio s'occupe du reste.

    Kiwio t'écoute, te connaît et te dit quoi faire aujourd'hui pour mieux manger. Pas un tableau de chiffres : des réponses, faites pour toi.

    PARLE, C'EST NOTÉ
    « Un bol de muesli, une banane et un café au lait. » En quelques secondes, ton repas est compté aliment par aliment : calories, protéines, glucides, lipides et 26 vitamines et minéraux. Pas de balance, pas de recherche interminable. Une portion floue ? Kiwio te le signale, et un toucher suffit pour corriger.

    DES CHIFFRES SCIENTIFIQUES, PAS INVENTÉS
    Chaque aliment est lu dans la table Ciqual de l'ANSES, la référence française de composition des aliments. Tes besoins suivent les références nutritionnelles de l'ANSES et l'enquête INCA 3, selon ton âge, ton sexe et ta situation. L'IA comprend ce que tu dis ; les chiffres, eux, sont calculés.

    UN BILAN QUI TE CONNAÎT VRAIMENT
    Sommeil, soleil, sport, régime, ressentis, journée type : en quatre petites étapes, une question à la fois, Kiwio fait ton portrait. Il en tire tes dix apports clés (vitamines D, B12 et C, fer, magnésium, calcium, zinc, iode, oméga-3 et fibres) et, pour chacun, ce qui pèse dessus chez toi : le thé pendant le repas, le peu de soleil, le poisson qui manque. Deux profils, deux bilans différents.

    QUOI FAIRE, DÈS AUJOURD'HUI
    - Ton récap du jour : ce qui t'a manqué hier, et un aliment simple pour le combler.
    - Ton Plan relie ce que tu ressens, tes objectifs et ton assiette.
    - Des idées de repas à garder dans ton Plan et des rappels que tu peux régler.

    TOUT NOTER, SANS EFFORT
    - Photographie ton assiette, scanne un code-barres ou cherche un aliment : tes récents et tes favoris en tête.
    - Des unités qui te parlent : pièce, poignée, carré, tablette.
    - Ton eau, ton poids, et Apple Santé : ton activité élargit ton budget du jour.
    - Des widgets pour l'écran d'accueil et l'écran verrouillé, et ta journée en direct dans la Dynamic Island.

    VOIS TES PROGRÈS
    Compare tes fibres, tes protéines et ton énergie sur deux périodes de sept jours. Retrouve les aliments notés chaque jour, tes dix apports et un check-in pour suivre ce que tu ressens.

    DES CONSEILS SANS PARTI PRIS
    Note les compléments que tu prends déjà dans Mon rituel. Garde des références en favoris et compare les formats disponibles dans le guide des marques. Les liens vont directement chez les fabricants. Kiwio ne touche aucune commission.

    KIWIO STANDARD OU KIWIO PREMIUM
    Kiwio Standard est gratuit : ton bilan, tes apports à renforcer et leurs causes, ton Journal avec calories et macros, la recherche et le code-barres, les widgets, 2 repas dictés et 3 repas en photo par jour.
    Kiwio Premium ajoute :
    - 60 repas dictés et 30 repas en photo par jour ;
    - le détail de tes vitamines et minéraux dans le Journal, avec le rapport oméga-6 / oméga-3 ;
    - les solutions à tes interactions et ton plan guidé pas à pas ;
    - tes courbes de progression depuis le départ ;
    - ton bilan de la semaine : ce qui t'a manqué, tes habitudes, et trois changements concrets ;
    - le conseil du jour, à cocher depuis son widget ;
    - la prise de sang, en bêta : photographie tes résultats ou dépose le PDF du laboratoire, les valeurs mesurées comptent dans tes apports, et ton document est lu, puis oublié.

    Kiwio ne remplace pas un avis médical, et sa lecture d'une prise de sang ne remplace pas celle d'un médecin : montre-lui toujours tes résultats. C'est ton compagnon bien-être au quotidien.

    Conditions d'utilisation (CGU) : https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
    Confidentialité : https://delicieuxvernet.github.io/kiwio/confidentialite.html
  FICHE

  promo_fiche = ENV["PROMO"].to_s.empty? ? <<~FICHE.strip : ENV["PROMO"]
    Tu manges souvent les mêmes plats ? Kiwio part de tes habitudes pour te proposer une idée de repas et t’aider à comprendre ce qui change dans tes apports.
  FICHE

  mots_cles_fiche = "nutrition,vitamines,minéraux,micronutriments,calories,repas,alimentation,compléments,fibres,fer"

  notes = ENV["WHATS_NEW"].to_s.empty? ? notes_fiche : ENV["WHATS_NEW"]

  # Les notes partout ; la description, le texte promo et les mots-clés
  # seulement en fr-FR (langue principale, la seule localisation de la fiche).
  get_all("/v1/appStoreVersions/#{version_id}/appStoreVersionLocalizations?limit=20").each do |l|
    loc = l.dig("attributes", "locale")
    attrs = { whatsNew: notes }
    if loc == "fr-FR"
      attrs[:description] = description_fiche
      attrs[:promotionalText] = promo_fiche
      attrs[:keywords] = mots_cles_fiche
    end
    write("fiche #{loc} (#{attrs.keys.join(", ")})", :patch, "/v1/appStoreVersionLocalizations/#{l["id"]}",
      { data: { type: "appStoreVersionLocalizations", id: l["id"], attributes: attrs } })
  end

  # L'adresse de confidentialité vit au niveau de l'app, pas de la version :
  # healthmap.fr ne répond plus depuis novembre 2026, et Apple ouvre ce lien.
  # Les fiches déjà publiées (non modifiables) répondent une erreur sans gravité.
  confidentialite = "https://delicieuxvernet.github.io/kiwio/confidentialite.html"
  get_all("/v1/apps/#{app_id}/appInfos?limit=5").each do |ai|
    get_all("/v1/appInfos/#{ai["id"]}/appInfoLocalizations?limit=20").each do |ail|
      next if ail.dig("attributes", "privacyPolicyUrl").to_s == confidentialite
      write("privacyPolicyUrl #{ail.dig("attributes", "locale")}", :patch,
        "/v1/appInfoLocalizations/#{ail["id"]}",
        { data: { type: "appInfoLocalizations", id: ail["id"],
                  attributes: { privacyPolicyUrl: confidentialite } } })
    end
  end

  code, v = req(:get, "/v1/appStoreVersions/#{version_id}")
  puts "
===== VERSION #{vs} ====="
  puts JSON.pretty_generate(code == 200 ? v["data"]["attributes"] : v)
  puts "PROCHAINE ÉTAPE : apply-app (build + infos review), puis screenshots, stage-version + send-submission."
  exit 0
end

# ── MODE price : changer le PRIX d'un abonnement, et rien d'autre ────────────
# `apply` sait déjà poser un prix, mais il touche aussi les localisations, la
# disponibilité, l'essai gratuit et la capture de review : beaucoup trop large
# quand une version est en attente de revue. Ce mode ne fait QUE le prix, sur un
# seul produit : point de prix France, puis égalisation sur tous les territoires
# (sans elle, seuls les Français verraient le nouveau tarif).
# Une BAISSE s'applique aux abonnés existants sans qu'ils aient rien à valider.
# ONLY_PRODUCT (obligatoire) · PRICE (défaut : le prix inscrit dans TARGETS).
if MODE == "price"
  product_id = ONLY_PRODUCT
  abort_with("price", 0, "ONLY_PRODUCT est obligatoire (ex. healthmap_annual)") if product_id.empty?
  spec = TARGETS[product_id]
  abort_with("price", 0, "produit inconnu : #{product_id}") unless spec
  target = ENV["PRICE"].to_s.strip.empty? ? spec[:price] : ENV["PRICE"].to_s.strip

  sub_id = nil
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      sub_id = s["id"] if s.dig("attributes", "productId") == product_id
    end
  end
  abort_with("price", 0, "#{product_id} introuvable") unless sub_id
  puts "Abonnement : #{product_id} (#{sub_id}) — prix cible #{target} €"

  found = find_price_point(sub_id, target)
  abort_with("price", 0, "aucun point de prix FRA proche de #{target}") unless found
  pp_id, real_price = found
  puts "Point de prix France retenu : #{real_price} €"

  # Sur un abonnement DÉJÀ APPROUVÉ, Apple n'accepte pas un prix « nu » : sans
  # `startDate` le POST est lu comme la création du prix INITIAL et rejeté
  # (« Initial price cannot be created again after subscription is approved »,
  # HTTP 409 — constaté le 21 août 2026, y compris avec preserveCurrentPrice
  # seul). Une date d'effet en fait un CHANGEMENT de prix, qui passe.
  # Conséquence : un changement de prix n'est JAMAIS immédiat. Par défaut on
  # vise le lendemain (UTC), au plus tôt. START_DATE (AAAA-MM-JJ) pour choisir.
  # `preserveCurrentPrice` : false (défaut ici) = les abonnés existants suivent
  # le nouveau tarif, ce qu'on veut pour une baisse ; PRESERVE_CURRENT_PRICE=1
  # les laisse sur leur prix actuel (défaut Apple).
  start_date = ENV["START_DATE"].to_s.strip
  start_date = (Time.now.utc + 24 * 3600).strftime("%Y-%m-%d") if start_date.empty?
  price_attrs = {
    preserveCurrentPrice: ENV["PRESERVE_CURRENT_PRICE"].to_s.strip == "1",
    startDate: start_date,
  }
  puts "Changement de prix : effet le #{start_date}, abonnés existants #{price_attrs[:preserveCurrentPrice] ? "sur leur prix actuel" : "sur le nouveau prix"}"

  # Grille courante : sert à l'idempotence (relancer le mode ne repose rien).
  current_pp_ids = []
  url = "/v1/subscriptions/#{sub_id}/prices?limit=200&fields[subscriptionPrices]=subscriptionPricePoint&include=subscriptionPricePoint&fields[subscriptionPricePoints]=customerPrice"
  while url
    code, body = req(:get, url)
    abort_with("prices (grille)", code, body) unless code == 200
    body["data"].each { |p| current_pp_ids << p.dig("relationships", "subscriptionPricePoint", "data", "id") }
    url = body.dig("links", "next")
  end

  if current_pp_ids.include?(pp_id)
    puts "  OK  prix France déjà à #{real_price} €"
  else
    ok, = write("prix France #{real_price} €", :post, "/v1/subscriptionPrices",
      { data: { type: "subscriptionPrices",
                attributes: price_attrs,
                relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                 subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: pp_id } } } } })
    exit 1 unless ok
  end

  target_ids = get_all("/v1/subscriptionPricePoints/#{pp_id}/equalizations?limit=200&fields[subscriptionPricePoints]=customerPrice")
    .map { |e| e["id"] }
  missing = target_ids - current_pp_ids
  if missing.empty?
    puts "  OK  grille déjà alignée (#{current_pp_ids.uniq.size} points de prix)"
  else
    ok_n = 0
    ko_n = 0
    first_error = nil
    missing.each do |eq_id|
      code, resp = req(:post, "/v1/subscriptionPrices",
        { data: { type: "subscriptionPrices",
                  attributes: price_attrs,
                  relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                   subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: eq_id } } } } })
      if (200..299).cover?(code)
        ok_n += 1
      else
        ko_n += 1
        first_error ||= [code, resp]
      end
    end
    puts "  alignement grille : #{ok_n} OK, #{ko_n} en échec (sur #{missing.size})"
    if first_error
      puts "  première erreur -> HTTP #{first_error[0]}"
      puts(first_error[1].is_a?(String) ? first_error[1] : JSON.pretty_generate(first_error[1]))
    end
    exit 1 if ok_n.zero?
  end

  puts "\n===== PRIX POSÉ ====="
  puts "#{product_id} : #{real_price} € en France, grille égalisée sur les autres territoires."
  puts "Les prix sont lus depuis StoreKit à l'exécution : aucun nouveau build n'est nécessaire."
  exit 0
end

# ── MODE tester-code : code promo « X offert(s) » pour les testeurs ──────────
# Demande fondateur (18 août) : un code partageable sur LinkedIn/aux amis, qui
# ouvre le Premium. Par défaut sur l'HEBDO (0,99 €/sem) : si un testeur oublie
# de résilier, il risque 0,99 € et non le tarif annuel.
# Depuis le 21 août le mode est paramétrable, pour poser aussi un code sur
# l'annuel (1 mois offert, décision fondateur).
# ONLY_PRODUCT ou TESTER_PRODUCT (défaut healthmap_weekly) ·
# TESTER_DURATION (défaut ONE_WEEK) · TESTER_CODE (défaut HAPPYTESTER2026) ·
# TESTER_REDEMPTIONS (défaut 500).
DUREES_OFFRE = {
  "ONE_WEEK" => "1 semaine offerte",
  "ONE_MONTH" => "1 mois offert",
  "TWO_MONTHS" => "2 mois offerts",
  "THREE_MONTHS" => "3 mois offerts",
  "SIX_MONTHS" => "6 mois offerts",
  "ONE_YEAR" => "1 an offert",
}.freeze

if MODE == "tester-code"
  product_id = [ENV["TESTER_PRODUCT"].to_s.strip, ONLY_PRODUCT, "healthmap_weekly"].find { |v| !v.empty? }
  duration = (ENV["TESTER_DURATION"].to_s.strip.empty? ? "ONE_WEEK" : ENV["TESTER_DURATION"].to_s.strip).upcase
  abort_with("tester-code", 0, "durée inconnue : #{duration}") unless DUREES_OFFRE.key?(duration)
  spec = TARGETS[product_id]
  abort_with("tester-code", 0, "produit inconnu : #{product_id}") unless spec
  code = (ENV["TESTER_CODE"].to_s.empty? ? "HAPPYTESTER2026" : ENV["TESTER_CODE"]).upcase
  redemptions = (ENV["TESTER_REDEMPTIONS"].to_s.empty? ? "500" : ENV["TESTER_REDEMPTIONS"]).to_i
  support = nil
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      support = s["id"] if s.dig("attributes", "productId") == product_id
    end
  end
  abort_with("tester-code", 0, "#{product_id} introuvable") unless support
  puts "Abonnement support : #{product_id} (#{support}) — #{DUREES_OFFRE[duration]}"

  # Le nom porte la durée : deux offres de durées différentes sur le même
  # abonnement ne se marchent donc pas dessus. Le nom historique de l'hebdo
  # (« Testeurs - 1 semaine offerte ») est reproduit à l'identique — relancer
  # le mode sans paramètre ne crée pas de doublon.
  offer_name = "Testeurs - #{DUREES_OFFRE[duration]}"
  existing = {}
  get_all("/v1/subscriptions/#{support}/offerCodes?limit=200").each { |x| existing[x.dig("attributes", "name")] = x["id"] }
  oc_id = existing[offer_name]

  if oc_id
    puts "Offre déjà présente (#{oc_id})"
  else
    grid, = offer_price_grid(support, spec[:price])
    abort_with("tester-code", 0, "aucun point de prix pour la grille") if grid.empty?
    puts "Grille de prix : #{grid.size} territoires"
    ok, resp = create_offer_code(support, offer_name,
      { offerMode: "FREE_TRIAL", duration: duration, numberOfPeriods: 1,
        customerEligibilities: %w[NEW EXISTING EXPIRED],
        offerEligibility: "STACK_WITH_INTRO_OFFERS" }, grid)
    exit 1 unless ok
    oc_id = resp.dig("data", "id")
  end

  # Expiration ~6 mois (Time.now = vrai Ruby CI).
  expiration = (Time.now + 180 * 24 * 3600).strftime("%Y-%m-%d")
  already = get_all("/v1/subscriptionOfferCodes/#{oc_id}/customCodes?limit=200")
  hit = already.find { |c| c.dig("attributes", "customCode").to_s.upcase == code }
  if hit
    puts "Custom code « #{code} » déjà créé (#{hit["id"]}), expire le #{hit.dig("attributes", "expirationDate")}"
  else
    ok, = create_custom_code(oc_id, code, redemptions, expiration)
    exit 1 unless ok
  end

  puts "
===== CODE TESTEURS PRÊT ====="
  periode = { "ONE_WEEK" => "sem", "ONE_MONTH" => "mois", "ONE_YEAR" => "an" }[spec[:period]] || "période"
  puts "Code           : #{code}"
  puts "Offre          : #{DUREES_OFFRE[duration]} (puis #{spec[:price]} €/#{periode} si non résilié)"
  puts "Utilisations   : #{redemptions} · expire le #{expiration}"
  puts "Lien direct    : https://apps.apple.com/redeem?ctx=offercodes&id=#{app_id}&code=#{code}"
  puts "Dans l'app     : paywall > « J'ai un code » (presentCodeRedemptionSheet)"
  exit 0
end

# ── MODE offers : codes promo (NAIA = 3 mois offerts / hebdo, LANCEMENT50 = -50% 1re année / annuel) ──
# NAIA était adossé au mensuel ; ce produit n'étant pas vendu (décision du
# 18 août 2026 : hebdo + annuel uniquement), l'offre passe sur l'HEBDO à durée
# identique (3 mois offerts). Un code adossé à un abonnement absent du paywall
# n'aurait jamais pu être utilisé.
if MODE == "offers"
  groups = get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200")
  subs = {}
  groups.each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      subs[s.dig("attributes", "productId")] = s["id"]
    end
  end
  weekly  = subs["healthmap_weekly"]
  annual  = subs["healthmap_annual"]
  # Le mensuel ne sert plus qu'au nettoyage de l'ancienne LANCEMENT50 : son
  # absence ne doit pas faire échouer le mode.
  monthly = subs["healthmap_monthly"]
  abort_with("offers", 0, "abonnements introuvables") unless weekly && annual
  puts "Hebdo : #{weekly} | Annuel : #{annual}"

  # Expiration des codes ~18 mois (Time.now = vrai Ruby CI, pas le sandbox Workflow).
  expiration = (Time.now + 550 * 24 * 3600).strftime("%Y-%m-%d")

  # Nettoyage : LANCEMENT50 était sur le mensuel ; le code passe sur l'annuel
  # (aucun code redeemable minté → suppression sûre, best-effort).
  legacy = {}
  if monthly
    get_all("/v1/subscriptions/#{monthly}/offerCodes?limit=200").each { |o| legacy[o.dig("attributes", "name")] = o["id"] }
  end
  if (old_id = legacy["LANCEMENT50 - -50% 3 mois"])
    uri = URI(BASE + "/v1/subscriptionOfferCodes/#{old_id}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    del = Net::HTTP::Delete.new(uri)
    del["Authorization"] = "Bearer #{token}"
    puts "Nettoyage ancienne LANCEMENT50 (mensuel) -> HTTP #{http.request(del).code}"
  end

  offers = [
    { sub: weekly, name: "NAIA - 3 mois offerts", code: "NAIA", redemptions: 20, target: nil,
      attrs: { offerMode: "FREE_TRIAL", duration: "THREE_MONTHS", numberOfPeriods: 1,
               customerEligibilities: %w[NEW EXISTING EXPIRED], offerEligibility: "STACK_WITH_INTRO_OFFERS" } },
    # -50% sur l'annuel : 1re année à ~25 € (au lieu de 50 €), puis 50 €/an.
    { sub: annual, name: "LANCEMENT50 annuel - -50% 1re annee", code: "LANCEMENT50", redemptions: 100, target: "25.00",
      attrs: { offerMode: "PAY_AS_YOU_GO", duration: "ONE_YEAR", numberOfPeriods: 1,
               customerEligibilities: %w[NEW EXPIRED], offerEligibility: "STACK_WITH_INTRO_OFFERS" } },
  ]

  failures = []
  pending = []
  offers.each do |o|
    label = o[:sub] == annual ? "annuel" : "hebdo"
    puts "\n--- #{o[:code]} (#{label}) ---"
    existing = {}
    get_all("/v1/subscriptions/#{o[:sub]}/offerCodes?limit=200").each { |x| existing[x.dig("attributes", "name")] = x["id"] }
    oc_id = existing[o[:name]]
    if oc_id
      puts "  offer code déjà présent (#{oc_id})"
    else
      # Grille de prix : prix réduit pour un -50%, prix de base sinon (essai gratuit).
      grid, real = offer_price_grid(o[:sub], o[:target] || TARGETS["healthmap_weekly"][:price])
      if grid.empty?
        puts "  ÉCHEC aucun point de prix pour la cible"
        failures << "#{o[:code]}: prix"
        next
      end
      puts "  prix par période retenu (FRA) : #{real} €" if o[:target]
      ok, resp = create_offer_code(o[:sub], o[:name], o[:attrs], grid)
      (failures << "#{o[:code]}: offer code"; next) unless ok
      oc_id = resp["data"]["id"]
    end

    # Custom code (idempotent) : ne créer que s'il manque encore.
    if custom_codes_of(oc_id).include?(o[:code])
      puts "  custom code « #{o[:code]} » déjà présent"
    else
      okc, resp = create_custom_code(oc_id, o[:code], o[:redemptions], expiration)
      unless okc
        codes = resp.is_a?(Hash) ? (resp["errors"] || []).map { |e| e["code"] } : []
        if codes.any? { |c| c.to_s.include?("APP_STATE_INVALID") || c.to_s.include?("SALABLE_STATE_INVALID") }
          # Apple refuse de générer un code redeemable tant que l'app/abonnement
          # n'est pas approuvé. Campagne prête ; code à générer post-approbation.
          puts "  ⏳ code « #{o[:code]} » en attente d'approbation de l'app (re-lancer ce mode après)"
          pending << o[:code]
        else
          failures << "#{o[:code]}: custom code"
        end
      end
    end
  end

  # Relit les codes custom sur les 2 abonnements
  puts "\n===== ÉTAT FINAL OFFER CODES ====="
  [weekly, annual].uniq.each do |sub_id|
    code, body = req(:get, "/v1/subscriptions/#{sub_id}/offerCodes?include=customCodes&limit=200")
    next unless code == 200
    (body["included"] || []).select { |i| i["type"] == "subscriptionOfferCodeCustomCodes" }.each do |c|
      a = c["attributes"]
      puts "  code=#{a["customCode"]} usages=#{a["numberOfCodes"]} expire=#{a["expirationDate"]} actif=#{a["active"]}"
    end
  end
  puts "\n===== RÉSUMÉ ====="
  puts "Campagnes offer codes : #{offers.map { |o| o[:name] }.join(" | ")}"
  puts "En attente d'approbation app (codes à générer après) : #{pending.join(", ")}" unless pending.empty?
  puts "Échecs : #{failures.join(" | ")}" unless failures.empty?
  puts "Tout est prêt." if failures.empty? && pending.empty?
  exit 0
end

# ── MODE screenshots : upload des captures de la fiche App Store (ordre inclus) ──
if MODE == "screenshots"
  display_type = ENV["DISPLAY_TYPE"] || "APP_IPHONE_67"
  version_id, = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable (1.0) trouvée") unless version_id
  locs = get_all("/v1/appStoreVersions/#{version_id}/appStoreVersionLocalizations?limit=20")
  loc = locs.find { |l| l.dig("attributes", "locale").to_s.start_with?("fr") } || locs[0]
  loc_id = loc["id"]
  puts "Version #{version_id} | Localisation #{loc.dig("attributes", "locale")} (#{loc_id}) | displayType #{display_type}"

  sets = get_all("/v1/appStoreVersionLocalizations/#{loc_id}/appScreenshotSets?limit=50")
  set = sets.find { |s| s.dig("attributes", "screenshotDisplayType") == display_type }
  if set
    set_id = set["id"]
    purge = get_all("/v1/appScreenshotSets/#{set_id}/appScreenshots?limit=50")
    puts "Set existant #{display_type} (#{set_id}) — purge de #{purge.size} captures pour re-upload propre"
    purge.each do |sc|
      uri = URI(BASE + "/v1/appScreenshots/#{sc["id"]}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      del = Net::HTTP::Delete.new(uri)
      del["Authorization"] = "Bearer #{token}"
      http.request(del)
    end
  else
    ok, resp = write("création set #{display_type}", :post, "/v1/appScreenshotSets",
      { data: { type: "appScreenshotSets",
                attributes: { screenshotDisplayType: display_type },
                relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc_id } } } } })
    exit 1 unless ok
    set_id = resp["data"]["id"]
  end

  # SCREENS_DIR permet de basculer de jeu de captures sans toucher au script
  # (appstore_screens = fiche 1.0 ; appstore_screens_v2 = nouveau design 1.0.1).
  screens_dir = ENV["SCREENS_DIR"].to_s.empty? ? "appstore_screens" : ENV["SCREENS_DIR"]
  files = Dir.glob(File.join(__dir__, screens_dir, "final_*.png")).sort
  puts "Dossier de captures : #{screens_dir}"
  puts "#{files.size} captures à uploader :"
  ids = []
  files.each do |png|
    id = upload_app_screenshot(set_id, png)
    ids << id if id
  end

  # Ordre d'affichage sur la fiche = ordre des fichiers (final_01..09).
  if ids.size > 1
    write("ordre des #{ids.size} captures", :patch, "/v1/appScreenshotSets/#{set_id}/relationships/appScreenshots",
      { data: ids.map { |i| { type: "appScreenshots", id: i } } })
  end

  puts "\n===== ÉTAT FINAL CAPTURES ====="
  get_all("/v1/appScreenshotSets/#{set_id}/appScreenshots?limit=50&fields[appScreenshots]=fileName,assetDeliveryState").each do |s|
    puts "  #{s.dig("attributes", "fileName")} -> #{s.dig("attributes", "assetDeliveryState", "state")}"
  end
  puts "#{ids.size}/#{files.size} uploadées"
  exit 0
end

# ── MODE submit : conformité export + soumission de la version à App Review ──
if MODE == "submit"
  version_id, vattrs = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable (1.0) trouvée") unless version_id
  puts "Version : #{vattrs["versionString"]} (#{version_id}) état=#{vattrs["appStoreState"]}"

  # Prix de l'app = GRATUIT (le schedule existe toujours mais peut être vide ;
  # requis même pour un freemium avec achats intégrés). On (re)pose le prix gratuit.
  free_id = nil
  url = "/v1/apps/#{app_id}/appPricePoints?filter[territory]=USA&limit=200&fields[appPricePoints]=customerPrice"
  while url
    code, body = req(:get, url)
    abort_with("appPricePoints", code, body) unless code == 200
    hit = body["data"].find { |p| p.dig("attributes", "customerPrice").to_f == 0.0 }
    (free_id = hit["id"]; break) if hit
    url = body.dig("links", "next")
  end
  if free_id
    write("prix de l'app = Gratuit", :post, "/v1/appPriceSchedules",
      { data: { type: "appPriceSchedules",
                relationships: {
                  app: { data: { type: "apps", id: app_id } },
                  baseTerritory: { data: { type: "territories", id: "USA" } },
                  manualPrices: { data: [{ type: "appPrices", id: "${p0}" }] } } },
        included: [{ type: "appPrices", id: "${p0}",
                    relationships: { appPricePoint: { data: { type: "appPricePoints", id: free_id } } } }] })
  else
    puts "  ÉCHEC point de prix gratuit introuvable"
  end

  # Note : conformité export déjà OK (build TestFlight) — pas dans les bloqueurs.
  # DAC7 « service personnel » : traité en amont si SUBMIT_DAC7 fourni (voir plus bas).

  # ── Abonnements D'ABORD (ordre critique) ─────────────────────────────────
  # Les abonnements doivent rejoindre le dossier AVANT tout contrôle de
  # complétude. Sinon le garde-fou « brouillon incomplet » sort en erreur sans
  # avoir jamais tenté de les soumettre : la version partait seule en review,
  # d'où le 2.1(b) « In-app purchase products could not be found » à répétition.
  # Après un refus, les abos sont en REJECTED et n'ont plus de version
  # modifiable : on la régénère en re-uploadant le screenshot de review.
  resubmittable_states = %w[READY_TO_SUBMIT REJECTED DEVELOPER_ACTION_NEEDED]
  # EXCLUDE_PRODUCTS (productIds séparés par des virgules) : abonnements à NE PAS
  # soumettre — un abo soumis mais introuvable dans l'app = refus 2.1(b) assuré.
  # Ex. healthmap_monthly : le paywall n'affiche que Annuel + Hebdo (shortPlan).
  excluded_products = ENV["EXCLUDE_PRODUCTS"].to_s.split(",").map(&:strip).reject(&:empty?)
  puts "Abonnements exclus de la soumission : #{excluded_products.join(", ")}" unless excluded_products.empty?
  presubmitted = []
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      st = s.dig("attributes", "state")
      next unless resubmittable_states.include?(st)
      pid = s.dig("attributes", "productId")
      if excluded_products.include?(pid)
        puts "  · #{pid} : état=#{st} → EXCLU (EXCLUDE_PRODUCTS)"
        next
      end
      puts "  · #{pid} : état=#{st} → soumission de l'abonnement"
      payload = { data: { type: "subscriptionSubmissions",
                          relationships: { subscription: { data: { type: "subscriptions", id: s["id"] } } } } }
      okc, resp = write("soumission abonnement #{pid}", :post, "/v1/subscriptionSubmissions", payload)

      detail = resp.is_a?(Hash) ? resp.dig("errors", 0, "detail").to_s : ""
      err_code = resp.is_a?(Hash) ? resp.dig("errors", 0, "code").to_s : ""
      needs_pending = detail.include?("pending version") || err_code.include?("RELATIONSHIP.INVALID")
      if !okc && needs_pending &&
         ENV["REVIEW_SCREENSHOT_PATH"].to_s != "" && File.exist?(ENV["REVIEW_SCREENSHOT_PATH"])
        code_shot, shot = req(:get, "/v1/subscriptions/#{s["id"]}/appStoreReviewScreenshot")
        if code_shot == 200 && shot["data"]
          write("suppression ancien screenshot (#{pid})", :delete,
            "/v1/subscriptionAppStoreReviewScreenshots/#{shot["data"]["id"]}", nil)
        end
        if upload_review_screenshot(s["id"], ENV["REVIEW_SCREENSHOT_PATH"])
          sleep 3
          okc, = write("soumission abonnement #{pid} (2e tentative)", :post,
            "/v1/subscriptionSubmissions", payload)
        end
      end
      presubmitted << pid if okc
    end
  end
  unless presubmitted.empty?
    puts "\nAbonnements repassés en soumission : #{presubmitted.join(", ")}"
    sleep 5
  end

  active_states = %w[WAITING_FOR_REVIEW IN_REVIEW]
  subs_list = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")

  # 0) PRIORITÉ : une soumission déjà PRÉPARÉE avec des items (montée via l'UI
  #    web — seule voie possible pour le 1er abonnement) doit être ENVOYÉE telle
  #    quelle, jamais détruite. On la soumet et on s'arrête là.
  staged_with_items = subs_list.filter_map do |s|
    next unless s.dig("attributes", "state") == "READY_FOR_REVIEW"
    items = get_all("/v1/reviewSubmissions/#{s["id"]}/items?limit=50")
    [s, items] if items.size.positive?
  end
  if staged_with_items.any?
    # Le nouveau workflow App Store Connect place le groupe et ses abonnements
    # dans le brouillon, mais leur API conserve encore l'état READY_TO_SUBMIT et
    # ne révèle pas leur relation dans reviewSubmissionItems. Pour une première
    # soumission : version + groupe + N abonnements = N + 2 éléments attendus.
    staged, staged_items = staged_with_items.max_by { |_, items| items.size }
    pending_subs = get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").flat_map do |g|
      get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50")
        .select { |s| s.dig("attributes", "state") == "READY_TO_SUBMIT" }
        .map { |s| s.dig("attributes", "productId") }
        .reject { |pid| excluded_products.include?(pid) }
    end
    expected_items = pending_subs.size + 2
    if staged_items.size < expected_items
      puts "\n⛔ ENVOI BLOQUÉ — brouillon incomplet :"
      puts "   #{staged_items.size} élément(s) présent(s), #{expected_items} attendu(s)"
      puts "   (version + groupe + #{pending_subs.size} abonnement(s))."
      pending_subs.each { |p| puts "     - #{p}" }
      puts "   Soumission #{staged["id"]} laissée préparée, non envoyée."
      exit 1
    end
    puts "Soumission préparée complète (#{staged["id"]}) :"
    puts "  #{staged_items.size} élément(s) pour #{pending_subs.size} abonnement(s)."
    # STAGE_ONLY doit être respecté ICI AUSSI : ce chemin envoyait à Apple même
    # en mode préparation (seul le chemin « nouvelle soumission » le vérifiait).
    if ENV["STAGE_ONLY"] == "1"
      puts "STAGE_ONLY=1 — soumission COMPLÈTE mais NON envoyée (#{staged["id"]})."
      puts "Pour l'envoyer : relancer submit sans STAGE_ONLY."
      exit 0
    end
    ok, = write("ENVOI de la soumission préparée", :patch, "/v1/reviewSubmissions/#{staged["id"]}",
      { data: { type: "reviewSubmissions", id: staged["id"], attributes: { submitted: true } } })
    exit 1 unless ok
    code, s = req(:get, "/v1/reviewSubmissions/#{staged["id"]}")
    puts "\n===== ÉTAT SOUMISSION ====="
    puts JSON.pretty_generate(code == 200 ? s["data"]["attributes"] : s)
    exit 0
  end

  # 1) La VERSION est-elle déjà en review active ? (idempotence : ne pas la
  #    re-soumettre, sinon 409 ITEM_PART_OF_ANOTHER_SUBMISSION).
  version_live = subs_list.any? { |s| active_states.include?(s.dig("attributes", "state")) }

  if version_live
    puts "Version déjà en review (soumission active) — on saute la re-soumission de la version."
  else
    # Nettoyer les soumissions bloquantes : après un refus la version reste piégée
    # dans une soumission UNRESOLVED_ISSUES (409 ITEM_PART_OF_ANOTHER_SUBMISSION),
    # et un run précédent a pu laisser une soumission vide READY_FOR_REVIEW.
    cancel_states = %w[READY_FOR_REVIEW UNRESOLVED_ISSUES]
    to_cancel = subs_list.select { |s| cancel_states.include?(s.dig("attributes", "state")) }
    to_cancel.each do |s|
      st = s.dig("attributes", "state")
      # L'API REFUSE le DELETE sur reviewSubmissions (403 FORBIDDEN_ERROR :
      # « Allowed operations are: CREATE, GET_COLLECTION, GET_INSTANCE,
      # UPDATE »). Une soumission préparée s'annule donc par PATCH, quel que
      # soit son état — sinon la version restait piégée en READY_FOR_REVIEW,
      # donc non éditable, et le build ne pouvait plus être remplacé.
      write("annulation soumission #{s["id"]} (#{st})", :patch,
        "/v1/reviewSubmissions/#{s["id"]}",
        { data: { type: "reviewSubmissions", id: s["id"], attributes: { canceled: true } } })
    end
    unless to_cancel.empty?
      10.times do
        sleep 3
        still = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
               .select { |s| (cancel_states + %w[CANCELING]).include?(s.dig("attributes", "state")) }
        break if still.empty?
        puts "  … annulation en cours (#{still.size} soumission(s) encore ouverte(s))"
      end
    end

    ok, resp = write("création de la soumission (version)", :post, "/v1/reviewSubmissions",
      { data: { type: "reviewSubmissions",
                attributes: { platform: "IOS" },
                relationships: { app: { data: { type: "apps", id: app_id } } } } })
    rev_id = resp["data"]["id"] if ok
    abort_with("reviewSubmissions", 0, "impossible de créer une soumission") unless rev_id

    write("ajout de la version à la soumission", :post, "/v1/reviewSubmissionItems",
      { data: { type: "reviewSubmissionItems",
                relationships: { reviewSubmission: { data: { type: "reviewSubmissions", id: rev_id } },
                                 appStoreVersion: { data: { type: "appStoreVersions", id: version_id } } } } })

    # Les ABONNEMENTS dans la MÊME soumission que la version — c'est ce
    # qu'exige un refus 2.1(b) (« IAP could not be found in the binary »).
    # `subscriptionSubmissions` échoue en 409 sur un abo rejeté (« no pending
    # version »), mais un abo revenu à READY_TO_SUBMIT peut s'attacher
    # directement comme item de la soumission.
    get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
      get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
        next unless s.dig("attributes", "state") == "READY_TO_SUBMIT"
        write("ajout de l'abonnement #{s.dig("attributes", "productId")} à la soumission",
          :post, "/v1/reviewSubmissionItems",
          { data: { type: "reviewSubmissionItems",
                    relationships: { reviewSubmission: { data: { type: "reviewSubmissions", id: rev_id } },
                                     subscription: { data: { type: "subscriptions", id: s["id"] } } } } })
      end
    end

    # STAGE_ONLY : on prépare la soumission (version + abos) SANS l'envoyer.
    # Utile tant qu'un prérequis hors-API manque (accord Paid Apps, vidéo
    # sandbox exigée par App Review) : envoyer trop tôt = refus assuré.
    if ENV["STAGE_ONLY"] == "1"
      puts "\nSTAGE_ONLY=1 — soumission PRÉPARÉE mais NON envoyée (#{rev_id})."
      puts "Contenu :"
      get_all("/v1/reviewSubmissions/#{rev_id}/items?limit=50").each do |it|
        rel = (it["relationships"] || {}).find { |_, v| v.is_a?(Hash) && v["data"] }
        puts "  - #{rel ? "#{rel[0]}:#{rel[1]["data"]["id"]}" : it.dig("attributes", "state")}"
      end
      puts "Pour l'envoyer : relancer submit sans STAGE_ONLY (elle sera envoyée telle quelle)."
      exit 0
    end

    write("SOUMISSION version à Apple (submitted=true)", :patch, "/v1/reviewSubmissions/#{rev_id}",
      { data: { type: "reviewSubmissions", id: rev_id, attributes: { submitted: true } } })
  end

  # 2) Soumettre les ABONNEMENTS via l'endpoint DÉDIÉ subscriptionSubmissions
  #    (fix refus 2.1(b) : le 1er abonnement DOIT partir avec la nouvelle version.
  #    'subscription' n'est PAS une relation de reviewSubmissionItems — l'API le
  #    refuse ENTITY_ERROR.RELATIONSHIP.UNKNOWN ; c'est subscriptionSubmissions).
  # ⚠️ Ne PAS filtrer sur le seul READY_TO_SUBMIT : après un refus App Review les
  # abonnements retombent en REJECTED, et les sauter ici empêchait la reprise
  # ci-dessous (régénération d'une pending version) de tourner — l'app repartait
  # donc en review SANS ses abonnements, d'où le 2.1(b) « could not be found »
  # à répétition. On traite aussi REJECTED / DEVELOPER_ACTION_NEEDED.
  submitted_subs = []
  resubmittable = %w[READY_TO_SUBMIT REJECTED DEVELOPER_ACTION_NEEDED]
  get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200").each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      state = s.dig("attributes", "state")
      next unless resubmittable.include?(state)
      pid = s.dig("attributes", "productId")
      puts "  · #{pid} : état=#{state} → tentative de soumission"
      sub_payload = { data: { type: "subscriptionSubmissions",
                  relationships: { subscription: { data: { type: "subscriptions", id: s["id"] } } } } }
      okc, resp = write("soumission abonnement #{pid}", :post, "/v1/subscriptionSubmissions", sub_payload)

      # Après un refus App Review, l'abonnement n'a plus de « pending version »
      # (409 ENTITY_ERROR.RELATIONSHIP.INVALID). Un PATCH de localisation à
      # l'identique est un no-op pour ASC (testé : le 409 persiste) — il faut
      # une modification RÉELLE pour régénérer un brouillon soumissible.
      # La moins invasive : supprimer puis re-uploader le screenshot de review
      # (même PNG → aucun changement visible, mais nouvelle version pending).
      # Le libellé exact varie selon l'état de départ (REJECTED vs READY_TO_SUBMIT) :
      # on tente la reprise dès qu'un échec évoque l'absence de version modifiable,
      # au lieu de matcher la seule phrase « no pending version ».
      detail = resp.is_a?(Hash) ? resp.dig("errors", 0, "detail").to_s : ""
      needs_pending = detail.include?("no pending version") ||
                      detail.include?("pending version") ||
                      detail.include?("RELATIONSHIP.INVALID") ||
                      (resp.is_a?(Hash) && resp.dig("errors", 0, "code").to_s.include?("RELATIONSHIP.INVALID"))
      if !okc && needs_pending &&
         ENV["REVIEW_SCREENSHOT_PATH"].to_s != "" && File.exist?(ENV["REVIEW_SCREENSHOT_PATH"])
        code_shot, shot = req(:get, "/v1/subscriptions/#{s["id"]}/appStoreReviewScreenshot")
        if code_shot == 200 && shot["data"]
          write("suppression ancien screenshot (#{pid})", :delete,
            "/v1/subscriptionAppStoreReviewScreenshots/#{shot["data"]["id"]}", nil)
        end
        if upload_review_screenshot(s["id"], ENV["REVIEW_SCREENSHOT_PATH"])
          sleep 3
          okc, = write("soumission abonnement #{pid} (2e tentative)", :post,
            "/v1/subscriptionSubmissions", sub_payload)
        end
      end

      submitted_subs << pid if okc
    end
  end
  puts "\nAbonnements soumis : #{submitted_subs.empty? ? "(aucun READY_TO_SUBMIT — déjà soumis ?)" : submitted_subs.join(", ")}"

  # 3) État final de toutes les soumissions
  puts "\n===== ÉTAT SOUMISSIONS ====="
  get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50").each do |s|
    a = s["attributes"]
    puts "  reviewSubmission #{s["id"]} → #{a["state"]} (soumis: #{a["submittedDate"] || "—"})"
  end
  exit 0
end

# ── MODE fix-meta : annule la soumission en cours + corrige les métadonnées ──
#    (refus 3.1.2(c) : lien CGU/EULA absent des métadonnées ; 2.5.1 : notes review
#     localisant HealthKit) et REND la version éditable pour que la soumission
#     version + 3 abonnements se fasse dans l'UI web (l'API interdit de soumettre
#     le 1er abonnement — FIRST_SUBSCRIPTION_MUST_BE_SUBMITTED_ON_VERSION).
if MODE == "fix-meta"
  terms_url = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
  privacy_url = "https://delicieuxvernet.github.io/kiwio/confidentialite.html"

  # 1) Rendre la version éditable : annuler toute soumission en cours.
  cancel_states = %w[READY_FOR_REVIEW WAITING_FOR_REVIEW UNRESOLVED_ISSUES]
  to_cancel = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
             .select { |s| cancel_states.include?(s.dig("attributes", "state")) }
  to_cancel.each do |s|
    st = s.dig("attributes", "state")
    # Une soumission PRÉPARÉE (READY_FOR_REVIEW, jamais envoyée) n'est ni
    # supprimable (403 : DELETE interdit sur reviewSubmissions) ni annulable
    # (409 « Resource is not in cancellable state »). Le seul moyen de libérer
    # la version est de RETIRER ses éléments : le brouillon redevient vide et
    # la version repasse éditable (on peut alors changer le build attaché).
    if st == "READY_FOR_REVIEW"
      items = get_all("/v1/reviewSubmissions/#{s["id"]}/items?limit=50")
      if items.empty?
        puts "  (soumission #{s["id"]} déjà vide)"
      else
        items.each do |it|
          write("retrait d'un élément du brouillon #{s["id"]}", :delete,
            "/v1/reviewSubmissionItems/#{it["id"]}", nil)
        end
      end
    else
      write("annulation soumission #{s["id"]} (#{st})", :patch,
        "/v1/reviewSubmissions/#{s["id"]}",
        { data: { type: "reviewSubmissions", id: s["id"], attributes: { canceled: true } } })
    end
  end
  unless to_cancel.empty?
    10.times do
      sleep 3
      still = get_all("/v1/apps/#{app_id}/reviewSubmissions?limit=50")
             .select { |s| (cancel_states + %w[CANCELING]).include?(s.dig("attributes", "state")) }
      break if still.empty?
      puts "  … annulation en cours (#{still.size})"
    end
  end

  version_id, vattrs = find_editable_version(app_id)
  abort_with("appStoreVersions", 0, "aucune version éditable") unless version_id
  puts "Version éditable : #{vattrs["versionString"]} état=#{vattrs["appStoreState"]}"

  # 2) Description : ajouter les liens CGU/EULA + confidentialité (idempotent,
  #    garde-fou 4000 caractères max imposé par Apple).
  footer = "\n\nConditions d'utilisation (CGU) : #{terms_url}\nConfidentialite : #{privacy_url}"
  # ⚠️ `healthmap.fr/terms` n'a JAMAIS existé (aucune route côté web) : la page
  # renvoyait un 404 rendu en JavaScript, donc HTTP 200 mais « Page introuvable »
  # à l'écran. C'est ce lien mort, présent dans la description ET dans le
  # paywall, qui a valu trois refus 3.1.2(c) — le reviewer cliquait et tombait
  # sur la 404. On le REMPLACE partout par l'EULA standard d'Apple.
  dead_terms = "https://healthmap.fr/terms"
  get_all("/v1/appStoreVersions/#{version_id}/appStoreVersionLocalizations?limit=20").each do |l|
    loc = l.dig("attributes", "locale")
    desc = l.dig("attributes", "description").to_s

    if desc.include?(dead_terms)
      fixed = desc.gsub(dead_terms, terms_url)
      write("remplacement du lien CGU mort dans description #{loc}", :patch,
        "/v1/appStoreVersionLocalizations/#{l["id"]}",
        { data: { type: "appStoreVersionLocalizations", id: l["id"],
                  attributes: { description: fixed } } })
      next
    end

    if desc.include?(terms_url)
      puts "  (description #{loc} : lien EULA valide déjà présent)"
      next
    end
    if (desc + footer).length > 4000
      puts "  ATTENTION description #{loc} trop longue pour ajouter les liens (#{desc.length} car.) — à faire en UI"
      next
    end
    write("liens CGU+confidentialité dans description #{loc}", :patch,
      "/v1/appStoreVersionLocalizations/#{l["id"]}",
      { data: { type: "appStoreVersionLocalizations", id: l["id"],
                attributes: { description: desc + footer } } })
  end

  # 3) URL de politique de confidentialité au niveau appInfo (best-effort).
  get_all("/v1/apps/#{app_id}/appInfos?limit=5").each do |ai|
    get_all("/v1/appInfos/#{ai["id"]}/appInfoLocalizations?limit=20").each do |ail|
      next if ail.dig("attributes", "privacyPolicyUrl").to_s == privacy_url
      write("privacyPolicyUrl #{ail.dig("attributes", "locale")}", :patch,
        "/v1/appInfoLocalizations/#{ail["id"]}",
        { data: { type: "appInfoLocalizations", id: ail["id"],
                  attributes: { privacyPolicyUrl: privacy_url } } })
    end
  end

  # 4) Notes de review : localiser HealthKit (2.5.1) + détailler les abonnements (2.1b/3.1.2c).
  notes = <<~NOTES.strip
    Kiwio is a French nutrition app. Demo account: audit-b@test.com

    NAVIGATION (new design in this version): five tabs at the bottom -
    Journal, Progres, Plan, Complements, Reglages (= Settings). There is no
    "Profil" tab: the profile and every account setting live in the Reglages
    tab (last tab).

    HOW TO FIND THE IN-APP PURCHASES (2.1(b))
    Open Reglages (last tab) and scroll past Journal alimentaire. Tap the
    Kiwio Premium card, then Passer a Premium to view the subscriptions.
    If no assessment has been completed, open Abonnement in Reglages
    and tap Decouvrir Kiwio Premium.
    The paywall displays the auto-renewable subscriptions of group Kiwio
    Premium with their names, durations and prices: Annual (30 EUR) and
    Weekly (0.99 EUR). Both subscriptions are already approved and on sale;
    this submission contains the app version only. The Monthly subscription
    is not displayed in the app.

    NEW IN 2.0.4: a "Recap du jour" screen opens once a day on launch (what
    was lowest the day before, and one simple food to add today). Premium
    users also get a weekly review card in the Progres tab once 10 meals
    are logged over at least 3 days in the last 7 days. Like the rest of the
    app, both are general wellness information, never medical advice.

    HEALTHKIT (2.5.1): Apple Health is read-only. Path: Reglages tab >
    "Apple Sante" row (section "Compte") > "Apple Sante" card (imports
    weight, steps and sleep). The Journal tab also reads active energy
    (kcal), shown as "kcal depensees" in the calories card.

    A screen recording captured on a physical iPhone was provided with
    version 1.0 (approved): Home Screen, sign-in with the demo account, core
    features, paywall and a successful sandbox purchase. The purchase flow
    is unchanged in this update apart from the comparison card shown first,
    and both subscriptions are already approved.

    Terms of Use (EULA): #{terms_url}
    Privacy Policy: #{privacy_url}
    (Both are also tappable at the bottom of the paywall in-app. The EULA
    link is also included in the App Description, per 3.1.2(c).)
  NOTES
  code, rd = req(:get, "/v1/appStoreVersions/#{version_id}/appStoreReviewDetail")
  if code == 200 && rd["data"]
    write("notes de review", :patch, "/v1/appStoreReviewDetails/#{rd["data"]["id"]}",
      { data: { type: "appStoreReviewDetails", id: rd["data"]["id"], attributes: { notes: notes } } })
  else
    write("notes de review (création)", :post, "/v1/appStoreReviewDetails",
      { data: { type: "appStoreReviewDetails", attributes: { notes: notes },
                relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version_id } } } } })
  end

  puts "\n===== MÉTADONNÉES CORRIGÉES ====="
  puts "Version #{vattrs["versionString"]} rendue éditable ; liens CGU+confidentialité + notes review posés."
  puts "PROCHAINE ÉTAPE (UI web) : soumettre la version 1.0 + les 3 abonnements ENSEMBLE."
  exit 0
end

groups = get_all("/v1/apps/#{app_id}/subscriptionGroups?limit=200")
abort_with("subscriptionGroups", 0, "aucun groupe d'abonnement") if groups.empty?

report = { mode: MODE, appId: app_id, groups: [] }
all_subs = {}
groups.each do |g|
  g_locs = get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptionGroupLocalizations?limit=50")
  subs = get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50")
  subs.each { |s| all_subs[s.dig("attributes", "productId")] = { id: s["id"], group: g["id"] } }
  report[:groups] << {
    id: g["id"], referenceName: g.dig("attributes", "referenceName"),
    localizations: g_locs.map { |l| l["attributes"].slice("locale", "name", "state") },
    subscriptions: subs.map { |s| sub_snapshot(s["id"]) },
  }
end

puts "\n===== ÉTAT ====="
puts JSON.pretty_generate(report)

exit 0 unless MODE == "apply"

# ── 2. APPLY ─────────────────────────────────────────────────────────────────
puts "\n===== APPLY ====="
group_id = groups[0]["id"]
failures = []

# Nom public du groupe requis pour "Prêt à soumettre"
if report[:groups][0][:localizations].empty?
  ok, = write("localisation fr-FR du groupe", :post, "/v1/subscriptionGroupLocalizations",
    { data: { type: "subscriptionGroupLocalizations",
              attributes: { locale: "fr-FR", name: "Kiwio Premium" },
              relationships: { subscriptionGroup: { data: { type: "subscriptionGroups", id: group_id } } } } })
  failures << "localisation groupe" unless ok
end

TARGETS.each do |product_id, spec|
  next unless ONLY_PRODUCT.empty? || ONLY_PRODUCT == product_id
  puts "\n--- #{product_id} ---"
  entry = all_subs[product_id]

  if entry.nil?
    ok, resp = write("création de l'abonnement", :post, "/v1/subscriptions",
      { data: { type: "subscriptions",
                attributes: { name: spec[:name], productId: product_id,
                              subscriptionPeriod: spec[:period], familySharable: false, groupLevel: spec[:level] || 1 },
                relationships: { group: { data: { type: "subscriptionGroups", id: group_id } } } } })
    (failures << "#{product_id}: création" ; next) unless ok
    entry = { id: resp["data"]["id"] }
  end
  sub_id = entry[:id]
  snap = sub_snapshot(sub_id)

  # Localisation fr-FR
  french_localizations = get_all("/v1/subscriptions/#{sub_id}/subscriptionLocalizations?limit=50")
                         .select { |l| l.dig("attributes", "locale").to_s.start_with?("fr") }
  if french_localizations.empty?
    ok, = write("localisation fr-FR", :post, "/v1/subscriptionLocalizations",
      { data: { type: "subscriptionLocalizations",
                attributes: { locale: "fr-FR", name: spec[:name], description: SUBSCRIPTION_DESCRIPTION },
                relationships: { subscription: { data: { type: "subscriptions", id: sub_id } } } } })
    failures << "#{product_id}: localisation" unless ok
  else
    french_localizations.each do |loc|
      next if loc.dig("attributes", "description").to_s == SUBSCRIPTION_DESCRIPTION
      # Apple verrouille DESCRIPTION dès que l'abonnement atteint READY_TO_SUBMIT.
      # La capture de revue et la note App Review portent alors le wording exact.
      puts "  INFO description fr-FR existante verrouillée par Apple"
    end
  end

  # Prix : base France, puis égalisation explicite sur tous les territoires —
  # un prix base seul laisse l'abonnement en MISSING_METADATA.
  found = find_price_point(sub_id, spec[:price])
  if found.nil?
    puts "  ÉCHEC aucun price point FRA proche de #{spec[:price]}"
    failures << "#{product_id}: price point introuvable"
  else
    pp_id, real_price = found
    puts "  cible #{spec[:price]} € → point de prix FRA retenu #{real_price} €"
    current = snap[:prices_fra].is_a?(Array) ? snap[:prices_fra].map { |p| p[:customerPrice] } : []
    if current.include?(real_price)
      puts "  OK  prix FRA déjà à #{real_price} €"
    else
      ok, = write("prix FRA #{real_price} €", :post, "/v1/subscriptionPrices",
        { data: { type: "subscriptionPrices",
                  relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                   subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: pp_id } } } } })
      failures << "#{product_id}: prix base" unless ok
    end

    # Aligne toute la grille sur le prix base validé : on pose les points de prix
    # égalisés absents de la grille courante (idempotent — un changement de prix
    # base laisse sinon les autres territoires sur l'ancien prix).
    target_ids = get_all("/v1/subscriptionPricePoints/#{pp_id}/equalizations?limit=200&fields[subscriptionPricePoints]=customerPrice")
      .map { |e| e["id"] }
    current_pp_ids = []
    url = "/v1/subscriptions/#{sub_id}/prices?limit=200&fields[subscriptionPrices]=subscriptionPricePoint&include=subscriptionPricePoint&fields[subscriptionPricePoints]=customerPrice"
    while url
      code, body = req(:get, url)
      abort_with("prices (grille)", code, body) unless code == 200
      body["data"].each { |p| current_pp_ids << p.dig("relationships", "subscriptionPricePoint", "data", "id") }
      url = body.dig("links", "next")
    end
    missing = target_ids - current_pp_ids
    if missing.empty?
      puts "  OK  grille alignée sur #{spec[:price]} € (#{current_pp_ids.uniq.size} points de prix)"
    else
      ok_n = ko_n = 0
      first_error = nil
      missing.each do |eq_id|
        code, resp = req(:post, "/v1/subscriptionPrices",
          { data: { type: "subscriptionPrices",
                    relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                     subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: eq_id } } } } })
        if (200..299).cover?(code)
          ok_n += 1
        else
          ko_n += 1
          first_error ||= [code, resp]
        end
      end
      puts "  alignement grille : #{ok_n} OK, #{ko_n} en échec (sur #{missing.size})"
      if first_error
        puts "  première erreur d'alignement -> HTTP #{first_error[0]}"
        puts(first_error[1].is_a?(String) ? first_error[1] : JSON.pretty_generate(first_error[1]))
      end
      failures << "#{product_id}: alignement grille (#{ko_n} échecs)" if ko_n > 0
    end
  end

  # Disponibilité : tous les territoires. Un sub fraîchement créé a une coquille
  # de dispo VIDE (territoriesCount=0) → il faut y ajouter les territoires, sinon
  # MISSING_METADATA. On crée si absente, sinon on complète les territoires.
  avail = snap[:availability]
  if !avail.is_a?(Hash)
    territories = get_all("/v1/territories?limit=200").map { |t| t["id"] }
    ok, = write("disponibilité (#{territories.size} territoires)", :post, "/v1/subscriptionAvailabilities",
      { data: { type: "subscriptionAvailabilities",
                attributes: { availableInNewTerritories: true },
                relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                 availableTerritories: { data: territories.map { |t| { type: "territories", id: t } } } } } })
    failures << "#{product_id}: disponibilité" unless ok
  elsif avail[:territoriesCount].to_i < 100
    territories = get_all("/v1/territories?limit=200").map { |t| t["id"] }
    ok, = write("disponibilité : ajout de #{territories.size} territoires", :post,
      "/v1/subscriptionAvailabilities/#{avail[:id]}/relationships/availableTerritories",
      { data: territories.map { |t| { type: "territories", id: t } } })
    failures << "#{product_id}: disponibilité (ajout)" unless ok
  else
    puts "  OK  disponibilité déjà sur #{avail[:territoriesCount]} territoires"
  end

  # Essai gratuit 7 j (best effort) : tentative globale, sinon par territoire
  if snap[:introOffers].empty?
    ok, = write("essai gratuit 7 j (tous territoires)", :post, "/v1/subscriptionIntroductoryOffers",
      { data: { type: "subscriptionIntroductoryOffers",
                attributes: { duration: "ONE_WEEK", offerMode: "FREE_TRIAL", numberOfPeriods: 1 },
                relationships: { subscription: { data: { type: "subscriptions", id: sub_id } } } } })
    unless ok
      territories = get_all("/v1/territories?limit=200").map { |t| t["id"] }
      ok_n = 0
      territories.each do |t|
        code, = req(:post, "/v1/subscriptionIntroductoryOffers",
          { data: { type: "subscriptionIntroductoryOffers",
                    attributes: { duration: "ONE_WEEK", offerMode: "FREE_TRIAL", numberOfPeriods: 1 },
                    relationships: { subscription: { data: { type: "subscriptions", id: sub_id } },
                                     territory: { data: { type: "territories", id: t } } } } })
        ok_n += 1 if (200..299).cover?(code)
      end
      puts "  essai 7 j par territoire : #{ok_n}/#{territories.size} OK"
      failures << "#{product_id}: essai 7 j" if ok_n == 0
    end
  end

  # Screenshot review : requis pour sortir de MISSING_METADATA. Une capture
  # COMPLETE peut néanmoins être obsolète : comparer son checksum au PNG rendu.
  shot = snap[:reviewScreenshot]
  png = ENV["REVIEW_SCREENSHOT_PATH"]
  desired_checksum =
    png && File.exist?(png) ? Digest::MD5.file(png).hexdigest : nil
  needs_upload =
    if shot.is_a?(String)
      true # absent
    elsif shot.dig("assetDeliveryState", "state") == "COMPLETE" &&
          desired_checksum &&
          shot["sourceFileChecksum"].to_s != desired_checksum
      code, response = req(:delete,
        "/v1/subscriptionAppStoreReviewScreenshots/#{shot[:id]}")
      locked = code == 409 &&
        Array(response.is_a?(Hash) ? response["errors"] : nil).any? do |error|
          error["code"] == "ENTITY_ERROR.MEDIA_ASSET_DELETE_NOT_ALLOWED"
        end
      if (200..299).cover?(code)
        puts "  OK  suppression screenshot review obsolète (HTTP #{code})"
        true
      elsif locked
        # Après un premier rattachement à une soumission, Apple conserve l'asset
        # COMPLETE mais interdit son remplacement. Il reste valide pour la revue.
        puts "  INFO screenshot review COMPLETE verrouillé par Apple"
        false
      else
        puts "  ÉCHEC suppression screenshot review obsolète -> HTTP #{code}"
        puts(response.is_a?(String) ? response : JSON.pretty_generate(response))
        failures << "#{product_id}: suppression screenshot obsolète"
        false
      end
    elsif shot.dig("assetDeliveryState", "state") == "COMPLETE"
      false
    else
      # réservation jamais finalisée (AWAITING_UPLOAD / FAILED) : suppression puis ré-upload
      ok, = write("suppression screenshot non finalisé", :delete,
        "/v1/subscriptionAppStoreReviewScreenshots/#{shot[:id]}", nil)
      failures << "#{product_id}: suppression screenshot non finalisé" unless ok
      ok
    end
  if needs_upload
    if png && File.exist?(png)
      failures << "#{product_id}: screenshot review" unless upload_review_screenshot(sub_id, png)
    else
      puts "  screenshot review manquant et REVIEW_SCREENSHOT_PATH non fourni"
      failures << "#{product_id}: screenshot review (aucun PNG)"
    end
  else
    puts "  OK  screenshot review déjà complet"
  end
end

# ── 3. État final ────────────────────────────────────────────────────────────
puts "\n===== ÉTAT FINAL ====="
final = {}
TARGETS.each_key do |product_id|
  entry = all_subs[product_id]
  final[product_id] = entry ? sub_snapshot(entry[:id]) : "ABSENT"
end
# Recharge la liste au cas où un abonnement vient d'être créé
if final.value?("ABSENT")
  groups.each do |g|
    get_all("/v1/subscriptionGroups/#{g["id"]}/subscriptions?limit=50").each do |s|
      pid = s.dig("attributes", "productId")
      final[pid] = sub_snapshot(s["id"]) if final[pid] == "ABSENT"
    end
  end
end
puts JSON.pretty_generate(final)

puts "\n===== RÉSUMÉ ====="
if failures.empty?
  puts "Toutes les écritures ont réussi."
else
  puts "Écritures en échec : #{failures.join(" | ")}"
  exit 1
end
