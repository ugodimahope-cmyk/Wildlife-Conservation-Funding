;; Animal GPS Tracker Contract
;; GPS tracking integration for endangered species monitoring with comprehensive data management

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ANIMAL_NOT_FOUND (err u101))
(define-constant ERR_DEVICE_NOT_FOUND (err u102))
(define-constant ERR_INVALID_COORDINATES (err u103))
(define-constant ERR_ALREADY_EXISTS (err u104))
(define-constant ERR_INVALID_DATA (err u105))
(define-constant ERR_DEVICE_INACTIVE (err u106))
(define-constant ERR_LOW_BATTERY (err u107))
(define-constant ERR_OUTSIDE_RANGE (err u108))
(define-constant ERR_INVALID_TIMESTAMP (err u109))

;; Platform constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant PLATFORM_FEE u250) ;; 2.5%
(define-constant MIN_BATTERY_LEVEL u20) ;; 20% minimum
(define-constant MAX_TRACKING_DISTANCE u100000) ;; 100km in meters
(define-constant ALERT_COOLDOWN u144) ;; 24 hours in blocks (10min blocks)

;; Location validation bounds (in hundredths of degrees)
(define-constant MIN_LATITUDE -9000)  ;; -90.00 degrees
(define-constant MAX_LATITUDE 9000)   ;; 90.00 degrees  
(define-constant MIN_LONGITUDE -18000) ;; -180.00 degrees
(define-constant MAX_LONGITUDE 18000)  ;; 180.00 degrees

;; Data structures for animal tracking
(define-map tracked-animals
    { animal-id: (string-ascii 64) }
    {
        species: (string-ascii 100),
        common-name: (string-ascii 100),
        age: uint,
        gender: (string-ascii 10),
        weight: uint,
        conservation-status: (string-ascii 30),
        tracker-id: (string-ascii 32),
        registered-by: principal,
        registration-date: uint,
        is-active: bool,
        last-location: {
            latitude: int,
            longitude: int,
            altitude: int,
            timestamp: uint
        },
        health-status: (string-ascii 20),
        migration-pattern: (string-ascii 50)
    }
)

;; GPS tracking devices registry
(define-map gps-devices
    { device-id: (string-ascii 32) }
    {
        manufacturer: (string-ascii 50),
        model: (string-ascii 50),
        firmware-version: (string-ascii 20),
        battery-level: uint,
        signal-strength: uint,
        installation-date: uint,
        last-maintenance: uint,
        is-active: bool,
        owned-by: principal,
        assigned-animal: (optional (string-ascii 64)),
        update-frequency: uint,
        total-locations-recorded: uint
    }
)

;; Location history tracking
(define-map location-history
    { animal-id: (string-ascii 64), timestamp: uint }
    {
        latitude: int,
        longitude: int,
        altitude: int,
        speed: uint,
        heading: uint,
        accuracy: uint,
        satellite-count: uint,
        battery-level: uint,
        temperature: int,
        activity-level: uint,
        data-hash: (buff 32)
    }
)

;; Movement alerts and notifications
(define-map movement-alerts
    { alert-id: uint }
    {
        animal-id: (string-ascii 64),
        alert-type: (string-ascii 30),
        latitude: int,
        longitude: int,
        timestamp: uint,
        severity: (string-ascii 10),
        description: (string-ascii 200),
        acknowledged: bool,
        resolved: bool,
        resolution-notes: (optional (string-ascii 300))
    }
)

;; Research zone definitions
(define-map research-zones
    { zone-id: (string-ascii 32) }
    {
        name: (string-ascii 100),
        center-lat: int,
        center-lon: int,
        radius: uint,
        zone-type: (string-ascii 30),
        created-by: principal,
        creation-date: uint,
        is-protected: bool,
        alert-on-entry: bool,
        alert-on-exit: bool
    }
)

;; Migration routes tracking
(define-map migration-routes
    { route-id: (string-ascii 32) }
    {
        species: (string-ascii 100),
        route-name: (string-ascii 100),
        start-lat: int,
        start-lon: int,
        end-lat: int,
        end-lon: int,
        season: (string-ascii 20),
        distance: uint,
        typical-duration: uint,
        documented-by: principal,
        verification-count: uint
    }
)

;; Platform state variables
(define-data-var next-alert-id uint u1)
(define-data-var total-animals-tracked uint u0)
(define-data-var total-locations-recorded uint u0)
(define-data-var platform-active bool true)
(define-data-var emergency-contact principal tx-sender)

;; Private utility functions
(define-private (is-valid-coordinates (lat int) (lon int))
    (and 
        (<= MIN_LATITUDE lat) (<= lat MAX_LATITUDE)
        (<= MIN_LONGITUDE lon) (<= lon MAX_LONGITUDE)
    )
)

(define-private (calculate-distance (lat1 int) (lon1 int) (lat2 int) (lon2 int))
    ;; Simplified distance calculation (not exact haversine, but sufficient for basic checks)
    (let (
        (dlat (if (>= lat1 lat2) (- lat1 lat2) (- lat2 lat1)))
        (dlon (if (>= lon1 lon2) (- lon1 lon2) (- lon2 lon1)))
    )
        (+ (* dlat dlat) (* dlon dlon))
    )
)

(define-private (check-zone-boundaries (lat int) (lon int) (zone-id (string-ascii 32)))
    (match (map-get? research-zones {zone-id: zone-id})
        zone-data
            (let (
                (center-lat (get center-lat zone-data))
                (center-lon (get center-lon zone-data))
                (radius (to-int (get radius zone-data)))
                (distance (calculate-distance lat lon center-lat center-lon))
            )
                (<= distance (* radius radius))
            )
        false
    )
)

(define-private (generate-movement-alert (animal-id (string-ascii 64)) (alert-type (string-ascii 30)) (lat int) (lon int) (description (string-ascii 200)))
    (let (
        (alert-id (var-get next-alert-id))
    )
        (map-set movement-alerts
            {alert-id: alert-id}
            {
                animal-id: animal-id,
                alert-type: alert-type,
                latitude: lat,
                longitude: lon,
                timestamp: stacks-block-height,
                severity: "medium",
                description: description,
                acknowledged: false,
                resolved: false,
                resolution-notes: none
            }
        )
        (var-set next-alert-id (+ alert-id u1))
        alert-id
    )
)

;; Public functions for animal registration
(define-public (register-animal (animal-id (string-ascii 64)) (species (string-ascii 100)) (common-name (string-ascii 100)) (age uint) (gender (string-ascii 10)) (weight uint) (conservation-status (string-ascii 30)) (tracker-id (string-ascii 32)))
    (let (
        (existing-animal (map-get? tracked-animals {animal-id: animal-id}))
    )
        (asserts! (is-none existing-animal) ERR_ALREADY_EXISTS)
        (asserts! (get is-active (unwrap! (map-get? gps-devices {device-id: tracker-id}) ERR_DEVICE_NOT_FOUND)) ERR_DEVICE_INACTIVE)
        
        (map-set tracked-animals
            {animal-id: animal-id}
            {
                species: species,
                common-name: common-name,
                age: age,
                gender: gender,
                weight: weight,
                conservation-status: conservation-status,
                tracker-id: tracker-id,
                registered-by: tx-sender,
                registration-date: stacks-block-height,
                is-active: true,
                last-location: {
                    latitude: 0,
                    longitude: 0,
                    altitude: 0,
                    timestamp: u0
                },
                health-status: "healthy",
                migration-pattern: "unknown"
            }
        )
        
        ;; Update device assignment
        (map-set gps-devices
            {device-id: tracker-id}
            (merge (unwrap-panic (map-get? gps-devices {device-id: tracker-id}))
                   {assigned-animal: (some animal-id)}
            )
        )
        
        (var-set total-animals-tracked (+ (var-get total-animals-tracked) u1))
        (ok animal-id)
    )
)

;; Register GPS tracking device
(define-public (register-device (device-id (string-ascii 32)) (manufacturer (string-ascii 50)) (model (string-ascii 50)) (firmware-version (string-ascii 20)))
    (let (
        (existing-device (map-get? gps-devices {device-id: device-id}))
    )
        (asserts! (is-none existing-device) ERR_ALREADY_EXISTS)
        
        (map-set gps-devices
            {device-id: device-id}
            {
                manufacturer: manufacturer,
                model: model,
                firmware-version: firmware-version,
                battery-level: u100,
                signal-strength: u80,
                installation-date: stacks-block-height,
                last-maintenance: stacks-block-height,
                is-active: true,
                owned-by: tx-sender,
                assigned-animal: none,
                update-frequency: u6, ;; Default 1 hour (6 blocks)
                total-locations-recorded: u0
            }
        )
        (ok device-id)
    )
)

;; Record GPS location data
(define-public (record-location (animal-id (string-ascii 64)) (latitude int) (longitude int) (altitude int) (speed uint) (heading uint) (accuracy uint) (satellite-count uint) (temperature int) (activity-level uint) (data-hash (buff 32)))
    (let (
        (animal-data (unwrap! (map-get? tracked-animals {animal-id: animal-id}) ERR_ANIMAL_NOT_FOUND))
        (device-data (unwrap! (map-get? gps-devices {device-id: (get tracker-id animal-data)}) ERR_DEVICE_NOT_FOUND))
        (current-time stacks-block-height)
    )
        (asserts! (get is-active animal-data) ERR_ANIMAL_NOT_FOUND)
        (asserts! (get is-active device-data) ERR_DEVICE_INACTIVE)
        (asserts! (is-valid-coordinates latitude longitude) ERR_INVALID_COORDINATES)
        (asserts! (>= (get battery-level device-data) MIN_BATTERY_LEVEL) ERR_LOW_BATTERY)
        
        ;; Record location in history
        (map-set location-history
            {animal-id: animal-id, timestamp: current-time}
            {
                latitude: latitude,
                longitude: longitude,
                altitude: altitude,
                speed: speed,
                heading: heading,
                accuracy: accuracy,
                satellite-count: satellite-count,
                battery-level: (get battery-level device-data),
                temperature: temperature,
                activity-level: activity-level,
                data-hash: data-hash
            }
        )
        
        ;; Update animal's last known location
        (map-set tracked-animals
            {animal-id: animal-id}
            (merge animal-data {
                last-location: {
                    latitude: latitude,
                    longitude: longitude,
                    altitude: altitude,
                    timestamp: current-time
                }
            })
        )
        
        ;; Update device statistics
        (map-set gps-devices
            {device-id: (get tracker-id animal-data)}
            (merge device-data {
                total-locations-recorded: (+ (get total-locations-recorded device-data) u1)
            })
        )
        
        ;; Check for movement alerts (simplified)
        (if (> speed u30) ;; High speed alert
            (generate-movement-alert animal-id "high-speed" latitude longitude "Animal moving at unusual speed")
            u0
        )
        
        (var-set total-locations-recorded (+ (var-get total-locations-recorded) u1))
        (ok current-time)
    )
)

;; Update device battery level
(define-public (update-battery-status (device-id (string-ascii 32)) (battery-level uint) (signal-strength uint))
    (let (
        (device-data (unwrap! (map-get? gps-devices {device-id: device-id}) ERR_DEVICE_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (get owned-by device-data)) ERR_NOT_AUTHORIZED)
        
        (map-set gps-devices
            {device-id: device-id}
            (merge device-data {
                battery-level: battery-level,
                signal-strength: signal-strength
            })
        )
        
        ;; Generate low battery alert if needed
        (if (< battery-level MIN_BATTERY_LEVEL)
            (match (get assigned-animal device-data)
                animal-id (generate-movement-alert animal-id "low-battery" 0 0 "Device battery critically low")
                u0
            )
            u0
        )
        
        (ok battery-level)
    )
)

;; Create research zone
(define-public (create-research-zone (zone-id (string-ascii 32)) (name (string-ascii 100)) (center-lat int) (center-lon int) (radius uint) (zone-type (string-ascii 30)) (is-protected bool))
    (let (
        (existing-zone (map-get? research-zones {zone-id: zone-id}))
    )
        (asserts! (is-none existing-zone) ERR_ALREADY_EXISTS)
        (asserts! (is-valid-coordinates center-lat center-lon) ERR_INVALID_COORDINATES)
        
        (map-set research-zones
            {zone-id: zone-id}
            {
                name: name,
                center-lat: center-lat,
                center-lon: center-lon,
                radius: radius,
                zone-type: zone-type,
                created-by: tx-sender,
                creation-date: stacks-block-height,
                is-protected: is-protected,
                alert-on-entry: true,
                alert-on-exit: true
            }
        )
        (ok zone-id)
    )
)

;; Acknowledge movement alert
(define-public (acknowledge-alert (alert-id uint))
    (let (
        (alert-data (unwrap! (map-get? movement-alerts {alert-id: alert-id}) ERR_INVALID_DATA))
    )
        (map-set movement-alerts
            {alert-id: alert-id}
            (merge alert-data {acknowledged: true})
        )
        (ok true)
    )
)

;; Read-only functions for data retrieval
(define-read-only (get-animal-info (animal-id (string-ascii 64)))
    (map-get? tracked-animals {animal-id: animal-id})
)

(define-read-only (get-device-info (device-id (string-ascii 32)))
    (map-get? gps-devices {device-id: device-id})
)

(define-read-only (get-location-history (animal-id (string-ascii 64)) (timestamp uint))
    (map-get? location-history {animal-id: animal-id, timestamp: timestamp})
)

(define-read-only (get-movement-alert (alert-id uint))
    (map-get? movement-alerts {alert-id: alert-id})
)

(define-read-only (get-research-zone (zone-id (string-ascii 32)))
    (map-get? research-zones {zone-id: zone-id})
)

(define-read-only (get-platform-stats)
    {
        total-animals: (var-get total-animals-tracked),
        total-locations: (var-get total-locations-recorded),
        next-alert-id: (var-get next-alert-id),
        platform-active: (var-get platform-active)
    }
)

