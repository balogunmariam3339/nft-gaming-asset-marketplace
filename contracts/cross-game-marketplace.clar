;; Cross-Game Marketplace Contract
;; Facilitates trading, renting, and royalty management across gaming platforms

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u400))
(define-constant err-listing-not-found (err u401))
(define-constant err-not-seller (err u402))
(define-constant err-insufficient-payment (err u403))
(define-constant err-nft-not-available (err u404))
(define-constant err-rental-active (err u405))
(define-constant err-rental-not-found (err u406))
(define-constant err-rental-expired (err u407))
(define-constant err-invalid-price (err u408))
(define-constant err-escrow-not-found (err u409))
(define-constant err-dispute-period-active (err u410))

;; Fee constants (basis points)
(define-constant marketplace-fee-rate u250)    ;; 2.5%
(define-constant rental-fee-rate u500)         ;; 5%
(define-constant creator-royalty-rate u500)    ;; 5%
(define-constant high-value-threshold u1000000) ;; 1 STX

;; Listing types
(define-constant listing-type-sale u1)
(define-constant listing-type-auction u2)
(define-constant listing-type-rental u3)

;; Rental status
(define-constant rental-status-active u1)
(define-constant rental-status-completed u2)
(define-constant rental-status-defaulted u3)

;; Data variables
(define-data-var next-listing-id uint u1)
(define-data-var next-rental-id uint u1)
(define-data-var next-escrow-id uint u1)
(define-data-var total-volume uint u0)
(define-data-var marketplace-fee-pool uint u0)
(define-data-var creator-royalty-pool uint u0)
(define-data-var dispute-period uint u1440) ;; blocks (~24 hours)

;; Data maps
(define-map marketplace-listings uint {
    seller: principal,
    nft-contract: principal,
    token-id: uint,
    listing-type: uint,
    price: uint,
    min-bid: (optional uint),
    auction-end: (optional uint),
    active: bool,
    created-at: uint,
    updated-at: uint
})

(define-map nft-rentals uint {
    owner: principal,
    renter: principal,
    nft-contract: principal,
    token-id: uint,
    rental-price: uint,
    duration: uint,
    start-time: uint,
    end-time: uint,
    status: uint,
    deposit: uint,
    auto-renew: bool
})

(define-map auction-bids {listing-id: uint, bidder: principal} {
    amount: uint,
    timestamp: uint,
    active: bool
})

(define-map high-value-escrows uint {
    buyer: principal,
    seller: principal,
    nft-contract: principal,
    token-id: uint,
    amount: uint,
    created-at: uint,
    dispute-deadline: uint,
    released: bool,
    disputed: bool
})

(define-map creator-earnings principal {
    total-royalties: uint,
    nfts-sold: uint,
    volume-generated: uint,
    last-payout: uint
})

(define-map user-trading-stats principal {
    items-bought: uint,
    items-sold: uint,
    total-spent: uint,
    total-earned: uint,
    reputation-score: uint,
    rentals-completed: uint
})

(define-map marketplace-metrics uint {
    daily-volume: uint,
    daily-transactions: uint,
    active-listings: uint,
    active-rentals: uint,
    date: uint
})

(define-map royalty-splits {nft-contract: principal, token-id: uint} {
    creator: principal,
    royalty-percentage: uint,
    total-paid: uint
})

;; Read-only functions
(define-read-only (get-listing (listing-id uint))
    (map-get? marketplace-listings listing-id)
)

(define-read-only (get-rental (rental-id uint))
    (map-get? nft-rentals rental-id)
)

(define-read-only (get-auction-bid (listing-id uint) (bidder principal))
    (map-get? auction-bids {listing-id: listing-id, bidder: bidder})
)

(define-read-only (get-escrow (escrow-id uint))
    (map-get? high-value-escrows escrow-id)
)

(define-read-only (get-creator-earnings (creator principal))
    (map-get? creator-earnings creator)
)

(define-read-only (get-user-stats (user principal))
    (map-get? user-trading-stats user)
)

(define-read-only (get-royalty-info (nft-contract principal) (token-id uint))
    (map-get? royalty-splits {nft-contract: nft-contract, token-id: token-id})
)

(define-read-only (calculate-fees (sale-price uint))
    (let (
        (marketplace-fee (/ (* sale-price marketplace-fee-rate) u10000))
        (creator-royalty (/ (* sale-price creator-royalty-rate) u10000))
        (total-fees (+ marketplace-fee creator-royalty))
        (seller-payout (- sale-price total-fees))
    )
        {
            marketplace-fee: marketplace-fee,
            creator-royalty: creator-royalty,
            total-fees: total-fees,
            seller-payout: seller-payout
        }
    )
)

(define-read-only (get-active-rentals-by-owner (owner principal))
    ;; In a real implementation, this would iterate through rentals
    ;; For now, return a simple count
    u0
)

(define-read-only (is-rental-active (rental-id uint))
    (match (map-get? nft-rentals rental-id)
        rental
        (and 
            (is-eq (get status rental) rental-status-active)
            (<= stacks-block-height (get end-time rental))
        )
        false
    )
)

;; Public functions
(define-public (list-nft-for-sale
    (nft-contract principal)
    (token-id uint)
    (price uint)
)
    (let (
        (listing-id (var-get next-listing-id))
    )
        (asserts! (> price u0) (err err-invalid-price))
        
        ;; Create listing
        (map-set marketplace-listings listing-id {
            seller: tx-sender,
            nft-contract: nft-contract,
            token-id: token-id,
            listing-type: listing-type-sale,
            price: price,
            min-bid: none,
            auction-end: none,
            active: true,
            created-at: stacks-block-height,
            updated-at: stacks-block-height
        })
        
        ;; Set up royalty info if not exists
        (if (is-none (map-get? royalty-splits {nft-contract: nft-contract, token-id: token-id}))
            (map-set royalty-splits {nft-contract: nft-contract, token-id: token-id} {
                creator: tx-sender,
                royalty-percentage: creator-royalty-rate,
                total-paid: u0
            })
            true
        )
        
        (var-set next-listing-id (+ listing-id u1))
        (ok listing-id)
    )
)

(define-public (buy-nft (listing-id uint) (payment uint))
    (match (map-get? marketplace-listings listing-id)
        listing
        (let (
            (sale-price (get price listing))
            (fees (calculate-fees sale-price))
            (seller (get seller listing))
            (nft-contract (get nft-contract listing))
            (token-id (get token-id listing))
        )
            (asserts! (get active listing) (err err-listing-not-found))
            (asserts! (>= payment sale-price) (err err-insufficient-payment))
            
            ;; Complete direct sale for now (escrow would be implemented separately)
            (begin
                ;; Distribute fees
                (var-set marketplace-fee-pool (+ (var-get marketplace-fee-pool) (get marketplace-fee fees)))
                (var-set creator-royalty-pool (+ (var-get creator-royalty-pool) (get creator-royalty fees)))
                
                ;; Update volume
                (var-set total-volume (+ (var-get total-volume) sale-price))
                
                ;; Update user stats
                (update-user-trading-stats tx-sender seller sale-price)
                
                (ok {sold: true, amount: sale-price, fees: (get total-fees fees)})
            )
        )
        (err err-listing-not-found)
    )
)

(define-public (list-nft-for-auction
    (nft-contract principal)
    (token-id uint)
    (min-bid uint)
    (auction-duration uint)
)
    (let (
        (listing-id (var-get next-listing-id))
        (auction-end (+ stacks-block-height auction-duration))
    )
        (asserts! (> min-bid u0) (err err-invalid-price))
        (asserts! (> auction-duration u0) (err err-invalid-price))
        
        (map-set marketplace-listings listing-id {
            seller: tx-sender,
            nft-contract: nft-contract,
            token-id: token-id,
            listing-type: listing-type-auction,
            price: u0,
            min-bid: (some min-bid),
            auction-end: (some auction-end),
            active: true,
            created-at: stacks-block-height,
            updated-at: stacks-block-height
        })
        
        (var-set next-listing-id (+ listing-id u1))
        (ok listing-id)
    )
)

(define-public (place-bid (listing-id uint) (bid-amount uint))
    (match (map-get? marketplace-listings listing-id)
        listing
        (begin
            (asserts! (get active listing) (err err-listing-not-found))
            (asserts! (is-eq (get listing-type listing) listing-type-auction) (err err-listing-not-found))
            (asserts! (< stacks-block-height (unwrap! (get auction-end listing) (err err-listing-not-found))) (err err-listing-not-found))
            (asserts! (>= bid-amount (unwrap! (get min-bid listing) (err err-invalid-price))) (err err-insufficient-payment))
            
            ;; Record bid
            (map-set auction-bids {listing-id: listing-id, bidder: tx-sender} {
                amount: bid-amount,
                timestamp: stacks-block-height,
                active: true
            })
            
            (ok true)
        )
        (err err-listing-not-found)
    )
)

(define-public (list-nft-for-rent
    (nft-contract principal)
    (token-id uint)
    (rental-price uint)
    (max-duration uint)
    (deposit-required uint)
)
    (let (
        (listing-id (var-get next-listing-id))
    )
        (asserts! (> rental-price u0) (err err-invalid-price))
        (asserts! (> max-duration u0) (err err-invalid-price))
        
        (map-set marketplace-listings listing-id {
            seller: tx-sender,
            nft-contract: nft-contract,
            token-id: token-id,
            listing-type: listing-type-rental,
            price: rental-price,
            min-bid: none,
            auction-end: none,
            active: true,
            created-at: stacks-block-height,
            updated-at: stacks-block-height
        })
        
        (var-set next-listing-id (+ listing-id u1))
        (ok listing-id)
    )
)

(define-public (rent-nft 
    (listing-id uint)
    (duration uint)
    (payment uint)
    (deposit uint)
)
    (match (map-get? marketplace-listings listing-id)
        listing
        (let (
            (rental-id (var-get next-rental-id))
            (start-time stacks-block-height)
            (end-time (+ start-time duration))
            (rental-price (get price listing))
            (owner (get seller listing))
        )
            (asserts! (get active listing) (err err-listing-not-found))
            (asserts! (is-eq (get listing-type listing) listing-type-rental) (err err-listing-not-found))
            (asserts! (>= payment rental-price) (err err-insufficient-payment))
            
            ;; Create rental agreement
            (map-set nft-rentals rental-id {
                owner: owner,
                renter: tx-sender,
                nft-contract: (get nft-contract listing),
                token-id: (get token-id listing),
                rental-price: rental-price,
                duration: duration,
                start-time: start-time,
                end-time: end-time,
                status: rental-status-active,
                deposit: deposit,
                auto-renew: false
            })
            
            ;; Calculate and distribute fees
            (let ((rental-fee (/ (* rental-price rental-fee-rate) u10000)))
                (var-set marketplace-fee-pool (+ (var-get marketplace-fee-pool) rental-fee))
            )
            
            (var-set next-rental-id (+ rental-id u1))
            (ok rental-id)
        )
        (err err-listing-not-found)
    )
)

(define-public (return-rented-nft (rental-id uint))
    (match (map-get? nft-rentals rental-id)
        rental
        (begin
            (asserts! (or 
                (is-eq tx-sender (get renter rental))
                (is-eq tx-sender (get owner rental))
            ) (err err-unauthorized))
            (asserts! (is-eq (get status rental) rental-status-active) (err err-rental-not-found))
            
            ;; Update rental status
            (map-set nft-rentals rental-id (merge rental {
                status: rental-status-completed
            }))
            
            ;; Return deposit if rental completed successfully
            (if (>= stacks-block-height (get end-time rental))
                (ok {returned: true, deposit-returned: (get deposit rental)})
                (ok {returned: true, deposit-returned: u0})
            )
        )
        (err err-rental-not-found)
    )
)

(define-public (cancel-listing (listing-id uint))
    (match (map-get? marketplace-listings listing-id)
        listing
        (begin
            (asserts! (is-eq tx-sender (get seller listing)) (err err-not-seller))
            (asserts! (get active listing) (err err-listing-not-found))
            
            ;; Deactivate listing
            (map-set marketplace-listings listing-id (merge listing {
                active: false,
                updated-at: stacks-block-height
            }))
            
            (ok true)
        )
        (err err-listing-not-found)
    )
)

(define-public (update-listing-price (listing-id uint) (new-price uint))
    (match (map-get? marketplace-listings listing-id)
        listing
        (begin
            (asserts! (is-eq tx-sender (get seller listing)) (err err-not-seller))
            (asserts! (get active listing) (err err-listing-not-found))
            (asserts! (> new-price u0) (err err-invalid-price))
            
            (map-set marketplace-listings listing-id (merge listing {
                price: new-price,
                updated-at: stacks-block-height
            }))
            
            (ok true)
        )
        (err err-listing-not-found)
    )
)

;; Escrow functions for high-value trades
(define-public (create-escrow-trade (listing-id uint) (payment uint))
    (match (map-get? marketplace-listings listing-id)
        listing
        (let (
            (escrow-id (var-get next-escrow-id))
            (dispute-deadline (+ stacks-block-height (var-get dispute-period)))
        )
            (map-set high-value-escrows escrow-id {
                buyer: tx-sender,
                seller: (get seller listing),
                nft-contract: (get nft-contract listing),
                token-id: (get token-id listing),
                amount: payment,
                created-at: stacks-block-height,
                dispute-deadline: dispute-deadline,
                released: false,
                disputed: false
            })
            
            (var-set next-escrow-id (+ escrow-id u1))
            (ok escrow-id)
        )
        (err err-listing-not-found)
    )
)

(define-public (release-escrow (escrow-id uint))
    (match (map-get? high-value-escrows escrow-id)
        escrow
        (begin
            (asserts! (or 
                (is-eq tx-sender (get buyer escrow))
                (>= stacks-block-height (get dispute-deadline escrow))
            ) (err err-dispute-period-active))
            (asserts! (not (get released escrow)) (err err-escrow-not-found))
            (asserts! (not (get disputed escrow)) (err err-dispute-period-active))
            
            ;; Release funds to seller
            (map-set high-value-escrows escrow-id (merge escrow {released: true}))
            
            ;; Update marketplace metrics
            (var-set total-volume (+ (var-get total-volume) (get amount escrow)))
            
            (ok true)
        )
        (err err-escrow-not-found)
    )
)

;; Administrative functions
(define-public (update-marketplace-fees (new-marketplace-fee uint) (new-rental-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        (asserts! (<= new-marketplace-fee u1000) (err err-invalid-price)) ;; Max 10%
        (asserts! (<= new-rental-fee u1000) (err err-invalid-price))       ;; Max 10%
        
        ;; In production, these would be updatable variables
        (ok true)
    )
)

(define-public (withdraw-marketplace-fees (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        (asserts! (<= amount (var-get marketplace-fee-pool)) (err err-insufficient-payment))
        
        (var-set marketplace-fee-pool (- (var-get marketplace-fee-pool) amount))
        (ok amount)
    )
)

;; Private helper functions
(define-private (complete-direct-sale 
    (seller principal)
    (sale-price uint)
    (marketplace-fee uint)
    (creator-royalty uint)
    (total-fees uint)
)
    (begin
        ;; Distribute fees
        (var-set marketplace-fee-pool (+ (var-get marketplace-fee-pool) marketplace-fee))
        (var-set creator-royalty-pool (+ (var-get creator-royalty-pool) creator-royalty))
        
        ;; Update volume
        (var-set total-volume (+ (var-get total-volume) sale-price))
        
        ;; Update user stats
        (update-user-trading-stats tx-sender seller sale-price)
        
        (ok {sold: true, amount: sale-price, fees: total-fees})
    )
)

(define-private (update-user-trading-stats (buyer principal) (seller principal) (amount uint))
    (let (
        (buyer-stats (default-to 
            {items-bought: u0, items-sold: u0, total-spent: u0, total-earned: u0, reputation-score: u100, rentals-completed: u0}
            (map-get? user-trading-stats buyer)
        ))
        (seller-stats (default-to
            {items-bought: u0, items-sold: u0, total-spent: u0, total-earned: u0, reputation-score: u100, rentals-completed: u0}
            (map-get? user-trading-stats seller)
        ))
    )
        ;; Update buyer stats
        (map-set user-trading-stats buyer (merge buyer-stats {
            items-bought: (+ (get items-bought buyer-stats) u1),
            total-spent: (+ (get total-spent buyer-stats) amount)
        }))
        
        ;; Update seller stats
        (map-set user-trading-stats seller (merge seller-stats {
            items-sold: (+ (get items-sold seller-stats) u1),
            total-earned: (+ (get total-earned seller-stats) amount)
        }))
        
        true
    )
)

;; title: cross-game-marketplace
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

