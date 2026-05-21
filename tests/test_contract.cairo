use starknet::{ContractAddress, SyscallResultTrait};
use core::num::traits::Zero;
use snforge_std::{declare, DeclareResultTrait, ContractClassTrait, CheatSpan, cheat_caller_address};
use first_cairo::RestrictedToken::{
    IRestrictedTokenDispatcher, IRestrictedTokenDispatcherTrait
};

fn ADMIN() -> ContractAddress {
    'admin'.try_into().unwrap()
}

fn USER1() -> ContractAddress {
    'user1'.try_into().unwrap()
}

fn USER2() -> ContractAddress {
    'user2'.try_into().unwrap()
}

fn deploy_contract(initial_supply: u256) -> IRestrictedTokenDispatcher {
    let mut calldata = array![];
    ADMIN().serialize(ref calldata);
    initial_supply.serialize(ref calldata);
    
    let (contract_address, _) = declare("RestrictedToken")
        .unwrap()
        .contract_class()
        .deploy(@calldata)
        .unwrap();
    IRestrictedTokenDispatcher { contract_address }
}

#[test]
fn test_constructor_and_view_functions() {
    let contract = deploy_contract(1000);
    
    assert(contract.name() == 'Restricted Token', 'Name mismatch');
    assert(contract.symbol() == 'RST', 'Symbol mismatch');
    assert(contract.decimals() == 0, 'Decimals mismatch');
    assert(contract.get_transfer_limit() == 10000, 'Default limit wrong');
    assert(contract.get_admin() == ADMIN(), 'Admin not set');
    assert(contract.balance_of(ADMIN()) == 1000, 'Initial supply wrong');
    assert(contract.total_supply() == 1000, 'Total supply wrong');
}

#[test]
fn test_transfer_success() {
    let contract = deploy_contract(0);
    
    // Mint to USER1 first
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Transfer from USER1 to USER2
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 100);
    
    assert(contract.balance_of(USER1()) == 900, 'Sender balance wrong');
    assert(contract.balance_of(USER2()) == 100, 'Recipient balance wrong');
}

#[test]
#[should_panic(expected: 'Insufficient balance')]
fn test_transfer_insufficient_balance() {
    let contract = deploy_contract(100);
    
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 200);
}

#[test]
#[should_panic(expected: 'Amount must be greater than 0')]
fn test_transfer_zero_amount() {
    let contract = deploy_contract(1000);
    
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.transfer(USER1(), 0);
}

#[test]
#[should_panic(expected: 'Cannot transfer to zero address')]
fn test_transfer_to_zero_address() {
    let contract = deploy_contract(1000);
    
    // Use actual zero address (0x0)
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.transfer(Zero::zero(), 100);
}

#[test]
fn test_approve_and_transfer_from() {
    let contract = deploy_contract(0);
    
    // Mint to USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Approve USER2 to spend
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 100);
    
    assert(contract.allowance(USER1(), USER2()) == 100, 'Allowance mismatch');
    
    // Transfer from USER1 using USER2's allowance
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.transfer_from(USER1(), USER2(), 50);
    
    assert(contract.balance_of(USER1()) == 950, 'Balance after transfer wrong');
    assert(contract.balance_of(USER2()) == 50, 'Recipient balance wrong');
    assert(contract.allowance(USER1(), USER2()) == 50, 'Allowance not deducted');
}

#[test]
#[should_panic(expected: 'Allowance exceeded')]
fn test_transfer_from_exceeds_allowance() {
    let contract = deploy_contract(0);
    
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 50);
    
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.transfer_from(USER1(), USER2(), 100);
}

#[test]
fn test_mint_and_burn() {
    let contract = deploy_contract(0);
    
    // Mint
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 500);
    
    assert(contract.balance_of(USER1()) == 500, 'Minted balance wrong');
    assert(contract.total_supply() == 500, 'Total supply after mint wrong');
    
    // Burn
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.burn(USER1(), 100);
    
    assert(contract.balance_of(USER1()) == 400, 'Balance after burn wrong');
    assert(contract.total_supply() == 400, 'Total supply after burn wrong');
}

#[test]
#[should_panic(expected: 'Caller is not admin')]
fn test_mint_by_non_admin() {
    let contract = deploy_contract(0);
    
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.mint(USER2(), 100);
}

#[test]
#[should_panic(expected: 'Account is revoked')]
fn test_revoke_prevents_transfer() {
    let contract = deploy_contract(0);
    
    // Mint to USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Revoke USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    assert(contract.is_revoked(USER1()), 'Not revoked');
    
    // Try transfer from revoked account - should fail
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 50);
}

#[test]
fn test_reinstate_revoked_account() {
    let contract = deploy_contract(0);
    
    // Mint to USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Revoke USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // Reinstate USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.reinstate(USER1());
    
    assert(!contract.is_revoked(USER1()), 'Still revoked after reinstate');
}

#[test]
fn test_update_transfer_limit() {
    let contract = deploy_contract(0);
    
    assert(contract.get_transfer_limit() == 10000, 'Default limit wrong');
    
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.update_transfer_limit(5000);
    
    assert(contract.get_transfer_limit() == 5000, 'Limit not updated');
}

#[test]
#[should_panic(expected: 'Exceeds max transfer limit')]
fn test_transfer_exceeds_limit() {
    let contract = deploy_contract(0);
    
    // Update limit to 100
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.update_transfer_limit(100);
    
    // Mint to USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Try to transfer 200 (exceeds limit of 100)
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 200);
}

// More tests for revoke feature
// Testing if revoked users can receive tokens (they shouldn't!)

#[test]
#[should_panic(expected: 'Account is revoked')]
fn test_revoke_prevents_receiving_transfer() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Ban USER2 from using the contract
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER2());
    
    // USER1 tries to send tokens to banned USER2 - this should fail!
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 50);
}

// Testing if banned users can approve others to spend their tokens (they can't!)
#[test]
#[should_panic(expected: 'Account is revoked')]
fn test_revoke_prevents_approval() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Ban USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // Banned USER1 tries to approve USER2 - this should fail!
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 100);
}

// Testing transfer_from when the sender is banned
#[test]
#[should_panic(expected: 'Account is revoked')]
fn test_transfer_from_with_revoked_sender() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // USER1 allows USER2 to spend 100 tokens
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 100);
    
    // Admin bans USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // USER2 tries to use the approval to move tokens from banned USER1 - should fail!
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.transfer_from(USER1(), USER2(), 50);
}

// Testing transfer_from when the person receiving is banned
#[test]
#[should_panic(expected: 'Account is revoked')]
fn test_transfer_from_with_revoked_recipient() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // USER1 allows USER2 to spend 100 tokens
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 100);
    
    // Admin bans themselves (just for testing!)
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(ADMIN());
    
    // USER2 tries to send tokens to banned ADMIN - should fail!
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.transfer_from(USER1(), ADMIN(), 50);
}

// Testing if we can ban the zero address (we shouldn't be able to!)
#[test]
#[should_panic(expected: 'Cannot revoke zero address')]
fn test_revoke_zero_address() {
    let contract = deploy_contract(0);
    
    // Try to ban address 0x0 - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(Zero::zero());
}

// Testing if we can ban someone who's already banned (we can't!)
#[test]
#[should_panic(expected: 'Already revoked')]
fn test_revoke_already_revoked_account() {
    let contract = deploy_contract(0);
    
    // Ban USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // Try to ban USER1 again - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
}

// Testing if we can unban someone who was never banned (we can't!)
#[test]
#[should_panic(expected: 'Account is not revoked')]
fn test_reinstate_non_revoked_account() {
    let contract = deploy_contract(0);
    
    // Try to unban USER1 who was never banned - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.reinstate(USER1());
}

// Testing if unbanning someone lets them transfer again (it should!)
#[test]
fn test_reinstate_allows_transfer() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // Ban USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // Unban USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.reinstate(USER1());
    
    // Now USER1 should be able to transfer again!
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.transfer(USER2(), 100);
    
    assert(contract.balance_of(USER1()) == 900, 'Balance after transfer wrong');
    assert(contract.balance_of(USER2()) == 100, 'Recipient balance wrong');
}

// Tests for minting (creating new tokens)

// Testing if we can mint 0 tokens (we can't!)
#[test]
#[should_panic(expected: 'Mint amount must be > 0')]
fn test_mint_zero_amount() {
    let contract = deploy_contract(0);
    
    // Try to mint 0 tokens - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 0);
}

// Testing if we can mint tokens to address 0x0 (we can't!)
#[test]
#[should_panic(expected: 'Cannot mint to zero address')]
fn test_mint_to_zero_address() {
    let contract = deploy_contract(0);
    
    // Try to mint to address 0x0 - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(Zero::zero(), 100);
}

// Tests for burning (destroying tokens)

// Testing if we can burn more tokens than someone has (we can't!)
#[test]
#[should_panic(expected: 'Burn exceeds balance')]
fn test_burn_exceeds_balance() {
    let contract = deploy_contract(0);
    
    // Give USER1 only 100 tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 100);
    
    // Try to burn 200 tokens (more than they have) - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.burn(USER1(), 200);
}

// Testing if we can burn 0 tokens (we can't!)
#[test]
#[should_panic(expected: 'Burn amount must be > 0')]
fn test_burn_zero_amount() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 100);
    
    // Try to burn 0 tokens - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.burn(USER1(), 0);
}

// Testing if we can burn from address 0x0 (we can't!)
#[test]
#[should_panic(expected: 'Cannot burn from zero address')]
fn test_burn_from_zero_address() {
    let contract = deploy_contract(0);
    
    // Try to burn from address 0x0 - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.burn(Zero::zero(), 100);
}

// Testing if regular users can burn tokens (they can't, only admin!)
#[test]
#[should_panic(expected: 'Caller is not admin')]
fn test_burn_by_non_admin() {
    let contract = deploy_contract(0);
    
    // Give USER1 some tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 100);
    
    // USER1 tries to burn their own tokens - this should fail! (only admin can burn)
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.burn(USER1(), 50);
}

// Tests for approve function

// Testing if we can approve address 0x0 to spend our tokens (we can't!)
#[test]
#[should_panic(expected: 'Cannot approve zero address')]
fn test_approve_zero_address() {
    let contract = deploy_contract(1000);
    
    // Try to approve address 0x0 - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.approve(Zero::zero(), 100);
}

// Tests for transfer limit (max amount you can send at once)

// Testing if we can set the limit to 0 (we can't!)
#[test]
#[should_panic(expected: 'Limit must be greater than 0')]
fn test_update_transfer_limit_to_zero() {
    let contract = deploy_contract(0);
    
    // Try to set limit to 0 - this should fail!
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.update_transfer_limit(0);
}

// Testing if regular users can change the limit (they can't, only admin!)
#[test]
#[should_panic(expected: 'Caller is not admin')]
fn test_update_transfer_limit_by_non_admin() {
    let contract = deploy_contract(0);
    
    // USER1 tries to change the limit - this should fail!
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.update_transfer_limit(5000);
}

// Testing if transfer_from also respects the limit (it should!)
#[test]
#[should_panic(expected: 'Exceeds max transfer limit')]
fn test_transfer_from_exceeds_limit() {
    let contract = deploy_contract(0);
    
    // Set limit to only 100 tokens per transfer
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.update_transfer_limit(100);
    
    // Give USER1 lots of tokens
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.mint(USER1(), 1000);
    
    // USER1 allows USER2 to spend 500 tokens
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.approve(USER2(), 500);
    
    // USER2 tries to transfer 200 (more than limit of 100) - this should fail!
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.transfer_from(USER1(), USER2(), 200);
}

// Tests to make sure only admin can do admin stuff

// Testing if regular users can ban others (they can't!)
#[test]
#[should_panic(expected: 'Caller is not admin')]
fn test_revoke_by_non_admin() {
    let contract = deploy_contract(0);
    
    // USER1 tries to ban USER2 - this should fail! (only admin can ban)
    cheat_caller_address(contract.contract_address, USER1(), CheatSpan::TargetCalls(1));
    contract.revoke(USER2());
}

// Testing if regular users can unban others (they can't!)
#[test]
#[should_panic(expected: 'Caller is not admin')]
fn test_reinstate_by_non_admin() {
    let contract = deploy_contract(0);
    
    // Admin bans USER1
    cheat_caller_address(contract.contract_address, ADMIN(), CheatSpan::TargetCalls(1));
    contract.revoke(USER1());
    
    // USER2 tries to unban USER1 - this should fail! (only admin can unban)
    cheat_caller_address(contract.contract_address, USER2(), CheatSpan::TargetCalls(1));
    contract.reinstate(USER1());
}

// Testing the constructor (when we first create the contract)

// Testing if we can create a contract with admin = 0x0 (we can't!)
#[test]
#[should_panic(expected: 'Admin cannot be zero address')]
fn test_constructor_zero_admin() {
    let mut calldata = array![];
    let zero_address: ContractAddress = Zero::zero();
    zero_address.serialize(ref calldata);
    1000_u256.serialize(ref calldata);
    
    // Try to deploy with zero address as admin - this should fail!
    let contract_class = declare("RestrictedToken").unwrap().contract_class();
    let (_contract_address, _) = contract_class.deploy(@calldata).unwrap_syscall();
}
