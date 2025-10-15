;; Gaming NFT Registry Contract
;; Manages cross-platform compatible gaming NFTs with metadata and upgrades

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u300))
(define-constant err-nft-not-found (err u301))
(define-constant err-not-owner (err u302))
(define-constant err-invalid-metadata (err u303))
(define-constant err-upgrade-not-allowed (err u304))
(define-constant err-platform-not-supported (err u305))
(define-constant err-insufficient-xp (err u306))

;; NFT trait definition
(define-trait nft-trait
    (
        (get-last-token-id () (response uint uint))
        (get-token-uri (uint) (response (optional (string-ascii 256)) uint))
        (get-owner (uint) (response (optional principal) uint))
    )
)

;; Data variables
(define-data-var next-token-id uint u1)
(define-data-var platform-count uint u0)
(define-data-var total-upgrades uint u0)
(define-data-var registry-fee uint u100000) ;; 0.1 STX in microstx

;; Asset rarity levels
(define-constant rarity-common u1)
(define-constant rarity-uncommon u2)
(define-constant rarity-rare u3)
(define-constant rarity-epic u4)
(define-constant rarity-legendary u5)

;; Asset categories
(define-constant category-weapon u1)
(define-constant category-armor u2)
(define-constant category-character u3)
(define-constant category-land u4)
(define-constant category-consumable u5)

;; Data maps
(define-map gaming-nfts uint {
    creator: principal,
    owner: principal,
    name: (string-ascii 64),
    description: (string-ascii 256),
    image-uri: (string-ascii 256),
    category: uint,
    rarity: uint,
    base-stats: {attack: uint, defense: uint, speed: uint, magic: uint},
    current-stats: {attack: uint, defense: uint, speed: uint, magic: uint},
    experience: uint,
    level: uint,
    upgrade-count: uint,
    created-at: uint,
    last-upgraded: uint
})

(define-map nft-platform-compatibility {token-id: uint, platform: (string-ascii 32)} {
    compatible: bool,
    platform-stats: {attack: uint, defense: uint, speed: uint, magic: uint},
    platform-metadata: (string-ascii 256)
})

(define-map supported-platforms (string-ascii 32) {
    active: bool,
    integration-fee: uint,
    stat-multiplier: uint,
    added-at: uint
})

(define-map nft-achievements uint {
    achievements: (list 10 (string-ascii 32)),
    total-battles: uint,
    wins: uint,
    losses: uint,
    rare-drops: uint
})

(define-map creator-royalties principal {
    total-earned: uint,
    royalty-rate: uint, ;; basis points (e.g., 500 = 5%)
    nfts-created: uint
})

(define-map nft-history uint (list 10 {
    action: (string-ascii 16),
    from: (optional principal),
    to: (optional principal),
    timestamp: uint,
    block-height: uint
}))

(define-map user-collections principal {
    total-nfts: uint,
    total-value: uint,
    favorite-category: uint,
    joined-at: uint
})

;; Read-only functions
(define-read-only (get-nft-details (token-id uint))
    (map-get? gaming-nfts token-id)
)

(define-read-only (get-nft-owner (token-id uint))
    (match (map-get? gaming-nfts token-id)
        nft (some (get owner nft))
        none
    )
)

(define-read-only (get-platform-compatibility (token-id uint) (platform (string-ascii 32)))
    (map-get? nft-platform-compatibility {token-id: token-id, platform: platform})
)

(define-read-only (get-supported-platform (platform (string-ascii 32)))
    (map-get? supported-platforms platform)
)

(define-read-only (get-nft-achievements (token-id uint))
    (map-get? nft-achievements token-id)
)

(define-read-only (get-creator-royalties (creator principal))
    (map-get? creator-royalties creator)
)

(define-read-only (get-user-collection (user principal))
    (map-get? user-collections user)
)

(define-read-only (calculate-nft-power (token-id uint))
    (match (map-get? gaming-nfts token-id)
        nft
        (let (
            (stats (get current-stats nft))
            (level (get level nft))
            (rarity (get rarity nft))
        )
            (ok (+
                (* (get attack stats) u10)
                (* (get defense stats) u8)
                (* (get speed stats) u6)
                (* (get magic stats) u12)
                (* level u50)
                (* rarity u100)
            ))
        )
        (err err-nft-not-found)
    )
)

(define-read-only (get-upgrade-cost (token-id uint))
    (match (map-get? gaming-nfts token-id)
        nft
        (let (
            (level (get level nft))
            (rarity (get rarity nft))
            (upgrades (get upgrade-count nft))
        )
            (ok (* (+ u100000 (* level u50000) (* rarity u25000) (* upgrades u10000)) u1))
        )
        (err err-nft-not-found)
    )
)

;; Public functions
(define-public (mint-gaming-nft
    (name (string-ascii 64))
    (description (string-ascii 256))
    (image-uri (string-ascii 256))
    (category uint)
    (rarity uint)
    (base-attack uint)
    (base-defense uint)
    (base-speed uint)
    (base-magic uint)
)
    (let (
        (token-id (var-get next-token-id))
        (base-stats {attack: base-attack, defense: base-defense, speed: base-speed, magic: base-magic})
    )
        (asserts! (<= rarity rarity-legendary) (err err-invalid-metadata))
        (asserts! (<= category category-consumable) (err err-invalid-metadata))
        (asserts! (and (> base-attack u0) (> base-defense u0)) (err err-invalid-metadata))
        
        ;; Create the NFT
        (map-set gaming-nfts token-id {
            creator: tx-sender,
            owner: tx-sender,
            name: name,
            description: description,
            image-uri: image-uri,
            category: category,
            rarity: rarity,
            base-stats: base-stats,
            current-stats: base-stats,
            experience: u0,
            level: u1,
            upgrade-count: u0,
            created-at: stacks-block-height,
            last-upgraded: u0
        })
        
        ;; Initialize achievements
        (map-set nft-achievements token-id {
            achievements: (list),
            total-battles: u0,
            wins: u0,
            losses: u0,
            rare-drops: u0
        })
        
        ;; Record creation in history
        (map-set nft-history token-id (list {
            action: "minted",
            from: none,
            to: (some tx-sender),
            timestamp: stacks-block-height,
            block-height: stacks-block-height
        }))
        
        ;; Update creator royalties
        (let ((creator-data (default-to 
            {total-earned: u0, royalty-rate: u500, nfts-created: u0}
            (map-get? creator-royalties tx-sender)
        )))
            (map-set creator-royalties tx-sender 
                (merge creator-data {nfts-created: (+ (get nfts-created creator-data) u1)})
            )
        )
        
        ;; Update user collection
        (let ((collection-data (default-to
            {total-nfts: u0, total-value: u0, favorite-category: category, joined-at: stacks-block-height}
            (map-get? user-collections tx-sender)
        )))
            (map-set user-collections tx-sender
                (merge collection-data {total-nfts: (+ (get total-nfts collection-data) u1)})
            )
        )
        
        ;; Update next token ID
        (var-set next-token-id (+ token-id u1))
        (ok token-id)
    )
)

(define-public (upgrade-nft (token-id uint) (stat-type (string-ascii 16)) (upgrade-amount uint))
    (match (map-get? gaming-nfts token-id)
        nft
        (begin
            (asserts! (is-eq (get owner nft) tx-sender) (err err-not-owner))
            (asserts! (>= (get experience nft) (* (get level nft) u100)) (err err-insufficient-xp))
            
            (let (
                (current-stats (get current-stats nft))
                (new-stats (if (is-eq stat-type "attack")
                    (merge current-stats {attack: (+ (get attack current-stats) upgrade-amount)})
                    (if (is-eq stat-type "defense")
                        (merge current-stats {defense: (+ (get defense current-stats) upgrade-amount)})
                        (if (is-eq stat-type "speed")
                            (merge current-stats {speed: (+ (get speed current-stats) upgrade-amount)})
                            (if (is-eq stat-type "magic")
                                (merge current-stats {magic: (+ (get magic current-stats) upgrade-amount)})
                                current-stats
                            )
                        )
                    )
                ))
                (new-level (+ (get level nft) u1))
            )
                ;; Update NFT with new stats
                (map-set gaming-nfts token-id (merge nft {
                    current-stats: new-stats,
                    level: new-level,
                    upgrade-count: (+ (get upgrade-count nft) u1),
                    last-upgraded: stacks-block-height,
                    experience: u0
                }))
                
                ;; Record upgrade in history
                (let ((current-history (default-to (list) (map-get? nft-history token-id))))
                    (map-set nft-history token-id (unwrap! (as-max-len? (append current-history {
                        action: "upgraded",
                        from: (some tx-sender),
                        to: (some tx-sender),
                        timestamp: stacks-block-height,
                        block-height: stacks-block-height
                    }) u10) (err err-invalid-metadata)))
                )
                
                (var-set total-upgrades (+ (var-get total-upgrades) u1))
                (ok true)
            )
        )
        (err err-nft-not-found)
    )
)

(define-public (add-platform-compatibility 
    (token-id uint) 
    (platform (string-ascii 32))
    (platform-stats {attack: uint, defense: uint, speed: uint, magic: uint})
    (platform-metadata (string-ascii 256))
)
    (match (map-get? gaming-nfts token-id)
        nft
        (begin
            (asserts! (is-eq (get owner nft) tx-sender) (err err-not-owner))
            (asserts! (is-some (map-get? supported-platforms platform)) (err err-platform-not-supported))
            
            (map-set nft-platform-compatibility {token-id: token-id, platform: platform} {
                compatible: true,
                platform-stats: platform-stats,
                platform-metadata: platform-metadata
            })
            (ok true)
        )
        (err err-nft-not-found)
    )
)

(define-public (add-supported-platform 
    (platform (string-ascii 32))
    (integration-fee uint)
    (stat-multiplier uint)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (map-set supported-platforms platform {
            active: true,
            integration-fee: integration-fee,
            stat-multiplier: stat-multiplier,
            added-at: stacks-block-height
        })
        
        (var-set platform-count (+ (var-get platform-count) u1))
        (ok true)
    )
)

(define-public (add-experience (token-id uint) (xp-amount uint) (achievement (optional (string-ascii 32))))
    (match (map-get? gaming-nfts token-id)
        nft
        (begin
            (asserts! (is-eq (get owner nft) tx-sender) (err err-not-owner))
            
            ;; Update NFT experience
            (map-set gaming-nfts token-id (merge nft {
                experience: (+ (get experience nft) xp-amount)
            }))
            
            ;; Add achievement if provided
            (match achievement
                achv
                (let ((current-achievements (default-to 
                    {achievements: (list), total-battles: u0, wins: u0, losses: u0, rare-drops: u0}
                    (map-get? nft-achievements token-id)
                )))
                    (map-set nft-achievements token-id (merge current-achievements {
                        achievements: (unwrap! (as-max-len? (append (get achievements current-achievements) achv) u10) (err err-invalid-metadata))
                    }))
                )
                true
            )
            (ok true)
        )
        (err err-nft-not-found)
    )
)

(define-public (transfer-nft (token-id uint) (new-owner principal))
    (match (map-get? gaming-nfts token-id)
        nft
        (begin
            (asserts! (is-eq (get owner nft) tx-sender) (err err-not-owner))
            
            ;; Update NFT owner
            (map-set gaming-nfts token-id (merge nft {owner: new-owner}))
            
            ;; Record transfer in history
            (let ((current-history (default-to (list) (map-get? nft-history token-id))))
                (map-set nft-history token-id (unwrap! (as-max-len? (append current-history {
                    action: "transferred",
                    from: (some tx-sender),
                    to: (some new-owner),
                    timestamp: stacks-block-height,
                    block-height: stacks-block-height
                }) u10) (err err-invalid-metadata)))
            )
            
            ;; Update user collections
            (let (
                (old-owner-data (default-to
                    {total-nfts: u0, total-value: u0, favorite-category: u1, joined-at: stacks-block-height}
                    (map-get? user-collections tx-sender)
                ))
                (new-owner-data (default-to
                    {total-nfts: u0, total-value: u0, favorite-category: (get category nft), joined-at: stacks-block-height}
                    (map-get? user-collections new-owner)
                ))
            )
                (map-set user-collections tx-sender
                    (merge old-owner-data {total-nfts: (- (get total-nfts old-owner-data) u1)})
                )
                (map-set user-collections new-owner
                    (merge new-owner-data {total-nfts: (+ (get total-nfts new-owner-data) u1)})
                )
            )
            (ok true)
        )
        (err err-nft-not-found)
    )
)

;; Administrative functions
(define-public (update-registry-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        (var-set registry-fee new-fee)
        (ok true)
    )
)

(define-public (disable-platform (platform (string-ascii 32)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (match (map-get? supported-platforms platform)
            platform-data
            (begin
                (map-set supported-platforms platform (merge platform-data {active: false}))
                (ok true)
            )
            (err err-platform-not-supported)
        )
    )
)

;; Private helper functions
(define-private (calculate-stat-boost (base-stat uint) (level uint) (rarity uint))
    (+ base-stat (* level u5) (* rarity u10))
)

(define-private (validate-stat-range (stat uint))
    (and (>= stat u1) (<= stat u1000))
)

;; title: gaming-nft-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

