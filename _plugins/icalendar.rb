require 'json'
require 'icalendar'
require 'date'

# If you are curious, how we can use named colors here, RFC 7986 passes the
# buck to W3C's css-color-3 specification
# https://icalendar.org/New-Properties-for-iCalendar-RFC-7986/5-9-color-property.html
# The value is a case-insensitive color name taken from the CSS3 set of
# names, defined in Section 4.3 of [W3C.REC-css3-color-20110607] The CSS3
# color spec reuses the X11 list, which was already being used for SVG
# wikipedia says: Extended colors are the result of merging specifications
# from HTML 4.01, CSS 2.0, SVG 1.0 and CSS3 User Interfaces (CSS3 UI).[6] 

# Current list is at https://www.w3.org/TR/css-color-3/#svg-color
COLOR_MAP = {
  # Default Color should be neutral
  "Event" => "dodgerblue",
  # These are unused event types
  "DeliveryEvent" => "ghostwhite",
  "EventSeries" => "ghostwhite",
  "PublicationEvent" => "ghostwhite",
  "SaleEvent" => "ghostwhite",
  # learning events go together in gold color
  "BusinessEvent" => "gold",
  "CourseInstance" => "gold",
  "EducationEvent" => "gold",
  "Hackathon" => "gold",
  "ChildrensEvent" => "deeppink",
  "ComedyEvent" => "tomato",
  "DanceEvent" => "tomato",
  "ExhibitionEvent" => "lightsalmon" ,
  "Festival" => "lightsalmon",
  "FoodEvent" => "orangered",
  "LiteraryEvent" => "mediumpurple",
  "MusicEvent" => "darkslateblue",
  "ScreeningEvent" => "lightskyblue",
  "SocialEvent" => "yellowgreen",
  "SportsEvent" => "darkorange",
  "TheaterEvent" => "lightskyblue",
  "VisualArtsEvent" => "lightskyblue"
}

def append_address_if_needed(str, obj, key)
  return unless obj.is_a? Hash
  if obj.has_key? key
    v = obj[key]
    if v.is_a? String and v!="NA"
      # No point in adding KA/IN
      return if key == 'addressCountry' and v.length == 2
      return if key == 'addressRegion' and v.length == 2
      return if key == 'postalCode' and v.length != 6 # PIN in India are six digits
      unless str.downcase.include? v.downcase
        o = "#{str}, #{v}" if str.length > 0
        o = v if str.length == 0
        str.replace(o)
      end
    end
  end
end

# TODO: This would be simpler as a JSONNET transformation
def get_location_as_text(location) # takes schema.org/Event.location
  if location.is_a? String
    return location
  end

  base = ""
  return "Bangalore" if location.nil?
  if location['@type'] == 'Place' 
    append_address_if_needed(base, location, 'name')
    append_address_if_needed(base, location, 'address')
    if location['address'].is_a?(Hash) and location['address']['@type'] == 'PostalAddress'
      append_address_if_needed(base, location['address'], 'streetAddress')
      append_address_if_needed(base, location['address'], 'addressLocality')
      append_address_if_needed(base, location['address'], 'addressRegion')
      append_address_if_needed(base, location['address'], 'addressCountry')
    end
  end
  base
end


# Icalendar escapes \n but writes a bare \r as is, which breaks the feed
def ical_text(s)
  s.is_a?(String) ? s.gsub(/\r\n?/, "\n") : s
end

def parse_datetime(s)
  return nil if s.nil?
  if s.length == 10
    return Icalendar::Values::Date.new Date.parse(s)
  else
    return Icalendar::Values::DateTime.new DateTime.parse(s)
  end
end

# Converts a valid schema.org/Event (or subclass)
# to a ICALENDAR object.
module Jekyll
  module ToIcal
    def to_ical(event_json, id)
      ics = Icalendar::Event.new
      begin
        event = JSON.parse event_json
      rescue StandardError => e
        print("Could not parse")
        print(event_json)
        return ""
      end
      type = Array(event['@type']).first
      ics.color = COLOR_MAP[type]
      ics.append_custom_property('X-BLR-TYPE', type) if type.is_a? String
      ics.description = ical_text(event['description'])
      # set geolocation if available in schema.org/Place
      if event['location'].is_a?(Hash) && event['location']['geo'].is_a?(Hash)
        geo = event['location']['geo'].values_at('latitude', 'longitude')
        ics.geo = geo.map(&:to_f) if geo.all? { |v| Float(v, exception: false) }
      end

      if event ['location'] && event['location'].is_a?(Array)
        if event['location'].size > 1
          Jekyll.logger.warn "Multiple locations found for event #{event['name']}"
        end
        ics.location = ical_text(get_location_as_text(event['location'][0]))
      elsif event['location']
        ics.location = ical_text(get_location_as_text(event['location']))
      end
      

      # if event['organizer'].is_a?(Hash) and event['organizer']['url'].is_a? String
      #   ics.organizer = Icalendar::Values::CalAddress.new(event['organizer']['url'], cn=event['organizer']['name'])
      # end
      ics.status = "CONFIRMED"
      ics.summary = ical_text(event['name'])
      ics.transp = "TRANSPARENT"
      ics.ip_class = "PUBLIC"

      ics.dtstart = parse_datetime(event['startDate'])
      ics.dtend = parse_datetime(event['endDate'])
      # An all-day DTEND is exclusive, but schema.org endDate is the last day
      ics.dtend = Icalendar::Values::Date.new(ics.dtend.value + 1) if ics.dtend.is_a?(Icalendar::Values::Date)
      # Some sources end an event before it starts, which RFC 5545 forbids
      ics.dtend = nil if ics.dtend && ics.dtstart && ics.dtend.value < ics.dtstart.value
      # Recurring events share a URL, but each occurrence has its own id
      ics.uid = "#{id}@blr.today"

      ics.url = event['url']
      # # TODO: Move this to a method
      # if event['image']
      #   if event['image'].is_a? String
      #     if event['image'].start_with?('http')
      #       ics.attach Icalendar::Values::Uri.new(event['image'])
      #     else
      #       data = JSON.parse(event['image'])
      #       if data.is_a? Hash
      #         if data['@type'] == 'ImageObject'
      #           if data['image'].is_a? String
      #             ics.attach Icalendar::Values::Uri.new(data['image'])
      #           elsif data['url'].is_a? String
      #             ics.attach Icalendar::Values::Uri.new(data['url'])
      #           end
      #         end
      #       end
      #     end
      #     ics.attach Icalendar::Values::Uri.new(event['image'])
      #   end
        
      # end
      keywords = event['keywords'].is_a?(String) ? event['keywords'].split(',') : Array(event['keywords'])
      unless keywords.empty?
        ics.categories = [Icalendar::Values::Helpers::Array.new(keywords.map(&:to_s), Icalendar::Values::Text, {}, delimiter: ',')]
      end
      ics.to_ical
    end
  end
end

Liquid::Template.register_filter(Jekyll::ToIcal)

# RFC 5545 caps lines at 75 octets, so long ones continue on a line starting with a space
def fold_ical_line(line)
  return line if line.bytesize <= 75

  parts = [+'']
  line.each_char do |ch|
    parts << +' ' if parts.last.bytesize + ch.bytesize > 75
    parts.last << ch
  end
  parts.join("\r\n")
end

# The layout's own lines end in LF, but RFC 5545 wants CRLF throughout
Jekyll::Hooks.register :pages, :post_render do |page|
  next unless page.output_ext == '.ics'

  page.output = page.output.split(/\r?\n/, -1).map { |l| fold_ical_line(l) }.join("\r\n")
end

Jekyll::Hooks.register :site, :post_read do |site|
  site.data['type_colors'] = COLOR_MAP
end
