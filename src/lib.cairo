#[starknet::contract]
pub mod RestrictedToken {
    use core::num::traits::Zero;
    use starknet::ContractAddress;
    use starknet::get_caller_address;
    use starknet::storage::{
        Map, StoragePathEntry, StoragePointerReadAccess, StoragePointerWriteAccess,
    };

    // max amount per transfer 
    const DEFAULT_MAX_LIMIT: u256 = 10000;
    const TOKEN_NAME: felt252 = 'Restricted Token';
    const TOKEN_SYMBOL: felt252 = 'RST';
    const TOKEN_DECIMALS: u8 = 0;

    #[storage]
    struct Storage {
        admin: ContractAddress,
        balances: Map<ContractAddress, u256>,
        allowances: Map<(ContractAddress, ContractAddress), u256>,
        total_supply: u256,
        max_transfer_limit: u256,
        revoked: Map<ContractAddress, bool>,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        Transfer: Transfer,
        Approval: Approval,
        Burn: Burn,
        Revoked: Revoked,
        Reinstated: Reinstated,
        LimitUpdated: LimitUpdated,
    }

    #[derive(Drop, starknet::Event)]
    struct Transfer {
        from: ContractAddress,
        to: ContractAddress,
        amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct Approval {
        owner: ContractAddress,
        spender: ContractAddress,
        amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct Burn {
        from: ContractAddress,
        amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct Revoked {
        account: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct Reinstated {
        account: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct LimitUpdated {
        old_limit: u256,
        new_limit: u256,
    }

    #[starknet::interface]
    pub trait IRestrictedToken<TContractState> {
        fn name(self: @TContractState) -> felt252;
        fn symbol(self: @TContractState) -> felt252;
        fn decimals(self: @TContractState) -> u8;
        fn transfer(ref self: TContractState, to: ContractAddress, amount: u256);
        fn approve(ref self: TContractState, spender: ContractAddress, amount: u256);
        fn transfer_from(ref self: TContractState, from: ContractAddress, to: ContractAddress, amount: u256);
        fn balance_of(self: @TContractState, account: ContractAddress) -> u256;
        fn allowance(self: @TContractState, owner: ContractAddress, spender: ContractAddress) -> u256;
        fn total_supply(self: @TContractState) -> u256;

        fn mint(ref self: TContractState, to: ContractAddress, amount: u256);
        fn burn(ref self: TContractState, from: ContractAddress, amount: u256);
        fn revoke(ref self: TContractState, account: ContractAddress);
        fn reinstate(ref self: TContractState, account: ContractAddress);
        fn update_transfer_limit(ref self: TContractState, new_limit: u256);

        fn is_revoked(self: @TContractState, account: ContractAddress) -> bool;
        fn get_transfer_limit(self: @TContractState) -> u256;
        fn get_admin(self: @TContractState) -> ContractAddress;
    }

    #[constructor]
    fn constructor(ref self: ContractState, admin: ContractAddress, initial_supply: u256) {
        assert(!admin.is_zero(), 'Admin cannot be zero address');

        self.admin.write(admin);
        self.max_transfer_limit.write(DEFAULT_MAX_LIMIT);

        self.balances.entry(admin).write(initial_supply);
        self.total_supply.write(initial_supply);

        self.emit(Transfer {
            from: Zero::zero(),
            to: admin,
            amount: initial_supply,
        });
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {

        fn assert_only_admin(self: @ContractState) {
            assert(
                self.admin.read() == get_caller_address(),
                'Caller is not admin'
            );
        }

        fn assert_not_revoked(self: @ContractState, account: ContractAddress) {
            assert(
                !self.revoked.entry(account).read(),
                'Account is revoked'
            );
        }

        // shared by transfer and transfer_from
        fn _transfer(
            ref self: ContractState,
            from: ContractAddress,
            to: ContractAddress,
            amount: u256
        ) {
            assert(!to.is_zero(), 'Cannot transfer to zero address');
            assert(amount > 0, 'Amount must be greater than 0');

            assert(
                amount <= self.max_transfer_limit.read(),
                'Exceeds max transfer limit'
            );

            self.assert_not_revoked(from);
            self.assert_not_revoked(to);

            let from_balance = self.balances.entry(from).read();
            assert(from_balance >= amount, 'Insufficient balance');

            self.balances.entry(from).write(from_balance - amount);
            self.balances.entry(to).write(self.balances.entry(to).read() + amount);

            self.emit(Transfer { from, to, amount });
        }
    }

    #[abi(embed_v0)]
    impl RestrictedTokenImpl of IRestrictedToken<ContractState> {

        // Standard ERC-20 view functions
        fn name(self: @ContractState) -> felt252 {
            TOKEN_NAME
        }

        fn symbol(self: @ContractState) -> felt252 {
            TOKEN_SYMBOL
        }

        fn decimals(self: @ContractState) -> u8 {
            TOKEN_DECIMALS
        }

        fn transfer(ref self: ContractState, to: ContractAddress, amount: u256) {
            let caller = get_caller_address();
            self._transfer(caller, to, amount);
        }

        fn approve(ref self: ContractState, spender: ContractAddress, amount: u256) {
            assert(!spender.is_zero(), 'Cannot approve zero address');
            let caller = get_caller_address();
            self.assert_not_revoked(caller);
            self.allowances.entry((caller, spender)).write(amount);
            self.emit(Approval { owner: caller, spender, amount });
        }

        fn transfer_from(
            ref self: ContractState,
            from: ContractAddress,
            to: ContractAddress,
            amount: u256
        ) {
            let caller = get_caller_address();

            let allowed = self.allowances.entry((from, caller)).read();
            assert(allowed >= amount, 'Allowance exceeded');

            self.allowances.entry((from, caller)).write(allowed - amount);

            self._transfer(from, to, amount);
        }

        fn mint(ref self: ContractState, to: ContractAddress, amount: u256) {
            self.assert_only_admin();
            assert(!to.is_zero(), 'Cannot mint to zero address');
            assert(amount > 0, 'Mint amount must be > 0');

            self.balances.entry(to).write(self.balances.entry(to).read() + amount);
            self.total_supply.write(self.total_supply.read() + amount);

            self.emit(Transfer {
                from: Zero::zero(),
                to,
                amount,
            });
        }

        fn burn(ref self: ContractState, from: ContractAddress, amount: u256) {
            self.assert_only_admin();
            assert(!from.is_zero(), 'Cannot burn from zero address');
            assert(amount > 0, 'Burn amount must be > 0');

            let balance = self.balances.entry(from).read();
            assert(balance >= amount, 'Burn exceeds balance');

            // Deduct from sender
            self.balances.entry(from).write(balance - amount);

            self.total_supply.write(self.total_supply.read() - amount);

            // Emit Transfer to zero address 
            let zero_address: ContractAddress = Zero::zero();
            self.emit(Transfer {
                from,
                to: zero_address,
                amount,
            });

            // Emit Burn event
            self.emit(Burn { from, amount });
        }

        fn revoke(ref self: ContractState, account: ContractAddress) {
            self.assert_only_admin();
            assert(!account.is_zero(), 'Cannot revoke zero address');
            assert(!self.revoked.entry(account).read(), 'Already revoked');

            self.revoked.entry(account).write(true);
            self.emit(Revoked { account });
        }

        fn reinstate(ref self: ContractState, account: ContractAddress) {
            self.assert_only_admin();
            assert(self.revoked.entry(account).read(), 'Account is not revoked');

            self.revoked.entry(account).write(false);
            self.emit(Reinstated { account });
        }

        fn update_transfer_limit(ref self: ContractState, new_limit: u256) {
            self.assert_only_admin();
            assert(new_limit > 0, 'Limit must be greater than 0');

            let old_limit = self.max_transfer_limit.read();
            self.max_transfer_limit.write(new_limit);

            self.emit(LimitUpdated { old_limit, new_limit });
        }

        fn balance_of(self: @ContractState, account: ContractAddress) -> u256 {
            self.balances.entry(account).read()
        }

        fn allowance(
            self: @ContractState,
            owner: ContractAddress,
            spender: ContractAddress
        ) -> u256 {
            self.allowances.entry((owner, spender)).read()
        }

        fn total_supply(self: @ContractState) -> u256 {
            self.total_supply.read()
        }

        fn is_revoked(self: @ContractState, account: ContractAddress) -> bool {
            self.revoked.entry(account).read()
        }

        fn get_transfer_limit(self: @ContractState) -> u256 {
            self.max_transfer_limit.read()
        }

        fn get_admin(self: @ContractState) -> ContractAddress {
            self.admin.read()
        }
    }
}
