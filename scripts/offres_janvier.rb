# Deux offres françaises validées pour le lancement de Kiwio 2.2.
# Aucun changement de tarif courant. Ne jamais afficher les codes retournés
# par Apple, ni écrire le code amis en clair dans un fichier de travail.
require "date"
require "securerandom"

module OffresJanvier
  extend self
  APP = "6775217627"
  PACKS = [
    { key: "public", name: "Kiwio Janvier 2027 - France - Annuel 15 EUR",
      mode: "PAY_AS_YOU_GO", duration: "ONE_YEAR", renew: true,
      end_date: "2027-01-31", limit: 100 },
    { key: "amis", name: "Kiwio Janvier 2027 - France - Amis 3 mois",
      mode: "FREE_TRIAL", duration: "THREE_MONTHS", renew: false,
      end_date: "2027-04-01", limit: 500 }
  ].freeze

  def guard(ok, message)
    abort "CONTROLE #{message}" unless ok
  end

  def apple(method, path, body = nil)
    code, response = req(method, "/v1/#{path}", body)
    unless (200..299).cover?(code)
      problems = response.is_a?(Hash) ? Array(response["errors"]) : []
      problems.each do |e|
        detail = e["detail"].to_s
        detail = detail.gsub(@private_code, "[masque]") if @private_code
        detail = detail.gsub(/AMIS[A-Z0-9]{6,}/i, "[masque]")
        puts "REFUS #{e['code']} #{e.dig('source','pointer')} #{detail[0,190]}"
      end
      abort "CONTROLE #{method} #{path.split('/').first} HTTP #{code}"
    end
    response
  end

  def list(path)
    res = apple(:get,path)
    guard(!res.dig("links","next"), "pagination inattendue #{path.split('/').first}")
    res.fetch("data")
  end

  def products
    groups = list("apps/#{APP}/subscriptionGroups?limit=200")
    groups.flat_map { |g| list("subscriptionGroups/#{g['id']}/subscriptions?limit=200") }
  end

  def regular_price(sub)
    prices = apple(:get,"subscriptions/#{sub}/prices?filter[territory]=FRA&include=subscriptionPricePoint&limit=200")
    guard(prices["data"].size == 1, "plusieurs prix de référence")
    point = prices.dig("data",0,"relationships","subscriptionPricePoint","data","id")
    base = prices.fetch("included",[]).find { |v| v["id"] == point }
    guard(base && base.dig("attributes","customerPrice").to_f == 30.0, "prix annuel différent de 30 EUR")
    puts "VERIF tarif annuel France 30 EUR"
  end

  def attributes_for(pack)
    { name: pack[:name], customerEligibilities: %w[NEW EXPIRED], offerEligibility: "REPLACE_INTRO_OFFERS",
      duration: pack[:duration], numberOfPeriods: 1, offerMode: pack[:mode], autoRenewEnabled: pack[:renew] }
  end

  def ensure_offer(sub, pack, price_id)
    offers = list("subscriptions/#{sub}/offerCodes?limit=200")
    found = offers.select { |o| o.dig("attributes","name") == pack[:name] }
    guard(found.size <= 1, "offre ambiguë")
    return found[0]["id"] if found.any?
    guard(@create, "offre absente #{pack[:key]}")
    guard(offers.count { |o| o.dig("attributes","active") } < 10, "plafond Apple atteint")
    refs, prices = build_offer_prices([["FRA",price_id]],pack[:renew])
    body = { data: { type: "subscriptionOfferCodes", attributes: attributes_for(pack), relationships: {
      subscription: { data: { type: "subscriptions", id: sub } }, prices: { data: refs } } }, included: prices }
    res = apple(:post,"subscriptionOfferCodes",body)
    puts "OFFRE créée #{pack[:key]}"
    res.fetch("data").fetch("id")
  end

  def verify_offer(id, pack, price_id)
    a = apple(:get, "subscriptionOfferCodes/#{id}").fetch("data").fetch("attributes")
    guard(a["active"] == true, "offre inactive")
    attributes_for(pack).each do |key, expected|
      actual = a[key.to_s]
      same = expected.is_a?(Array) ? Array(actual).sort == expected.sort : actual == expected
      guard(same, "écart #{pack[:key]} #{key} #{actual.inspect}")
    end
    rows = list("subscriptionOfferCodes/#{id}/prices?include=territory,subscriptionPricePoint&limit=200")
    guard(rows.size == 1 && rows.first.dig("relationships","territory","data","id") == "FRA", "territoire différent de FRA")
    point = rows.first.dig("relationships","subscriptionPricePoint","data","id")
    guard(pack[:renew] ? point == price_id : point.nil?, "palier de prix non conforme")
    puts "VERIF #{pack[:key]} FRA #{a['duration']} #{a['offerMode']} NEW EXPIRED renouvellement=#{a['autoRenewEnabled']}"
  end

  def batches(id)
    list("subscriptionOfferCodes/#{id}/customCodes?limit=200")
  end

  def issue(id, pack)
    existing = batches(id)
    guard(existing.size <= 1, "plusieurs lots")
    if existing.empty?
      guard(@create, "lot absent #{pack[:key]}")
      guard(Date.today == Date.new(2027,1,1), "dates de campagne à revoir")
      code = pack[:renew] ? "KIWIO50" : "AMIS" + SecureRandom.alphanumeric(10).upcase
      @private_code = code unless pack[:renew]
      body = { data: { type: "subscriptionOfferCodeCustomCodes",
        attributes: { customCode: code, numberOfCodes: pack[:limit], expirationDate: pack[:end_date] },
        relationships: { offerCode: { data: { type: "subscriptionOfferCodes", id: id } } } } }
      apple(:post,"subscriptionOfferCodeCustomCodes",body)
      puts "LOT créé #{pack[:key]}"
    end
    records = batches(id)
    guard(records.size == 1, "lot absent ou dupliqué")
    a = records.first["attributes"]
    guard(a["active"] && a["numberOfCodes"] == pack[:limit] && a["expirationDate"] == pack[:end_date], "lot non conforme")
    value = a["customCode"].to_s
    if pack[:renew]
      guard(value == "KIWIO50", "code public différent")
    else
      guard(value.match?(/\AAMIS[A-Z0-9]{10}\z/), "format code amis")
      # Le destinataire éphémère est le seul à pouvoir lire le reçu.
      puts "RECU #{seal(value)}"
    end
    puts "VALIDE #{pack[:key]} actif=#{a['active']} plafond=#{a['numberOfCodes']} expiration=#{a['expirationDate']}"
  end

  def seal(value)
    Base64.strict_encode64(@recipient.encrypt(value, {
      "rsa_padding_mode" => "oaep", "rsa_oaep_md" => "sha256", "rsa_mgf1_md" => "sha256"
    }))
  end

  def run(app)
    guard(app == APP && %w[audit offers].include?(MODE), "cible incohérente")
    @create = MODE == "offers"
    der = Base64.urlsafe_decode64(ENV.fetch("RECU"))
    guard(Digest::SHA256.hexdigest(der) == "536f6e76f936c3bf2dd62263cf17ddf802a597bc1494b95e77785d4874bb8b9a", "destinataire incorrect")
    @recipient = OpenSSL::PKey.read(der)
    guard(!@recipient.private? && !seal("test").empty?, "remise privée indisponible")
    annual = products.select { |s| s.dig("attributes","productId") == "healthmap_annual" &&
            s.dig("attributes","state") == "APPROVED" && s.dig("attributes","subscriptionPeriod") == "ONE_YEAR" }
    guard(annual.size == 1, "abonnement annuel absent")
    sub = annual.first["id"]
    regular_price(sub)
    price, amount = find_price_point(sub,"15.00")
    guard(price && amount.to_f == 15.0 && territory_of(price) == "FRA", "prix 15 EUR absent")
    puts "VERIF promotion France 15 EUR"
    PACKS.each do |pack|
      next if @create && pack[:key] != "amis"
      id = ensure_offer(sub, pack, price)
      verify_offer(id, pack, price)
      if @create
        issue(id, pack)
      else
        custom = batches(id)
        one_time = list("subscriptionOfferCodes/#{id}/oneTimeUseCodes?limit=200")
        puts "VERIF #{pack[:key]} lots personnalisés=#{custom.size} lots individuels=#{one_time.size}"
        issue(id,pack) if custom.any?
      end
    end
    regular_price(sub)
    puts(@create ? "VERIF offre gratuite conforme" : "VERIF paramètres des deux offres conformes")
  end
end
