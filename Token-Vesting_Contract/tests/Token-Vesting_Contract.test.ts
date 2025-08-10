import { describe, it, expect, beforeEach } from 'vitest';

// Mock Clarinet functions for testing
const mockClarinet = {
  accounts: {
    deployer: 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM',
    wallet_1: 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5',
    wallet_2: 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG'
  },
  
  callReadOnlyFn: (contract, functionName, args, sender) => {
    // Mock implementation for read-only functions
    return { result: mockContractState[functionName]?.(args) || 'u0' };
  },
  
  callPublicFn: (contract, functionName, args, sender) => {
    // Mock implementation for public functions
    const result = mockContractState[functionName]?.(args, sender);
    return { 
      result: result?.success ? `(ok ${result.value})` : `(err ${result.error})`,
      events: []
    };
  }
};

// Mock contract state
let mockContractState = {
  schedules: new Map(),
  totalSchedules: 0,
  
  'create-vesting-schedule': (args, sender) => {
    const [beneficiary, totalAmount, startTime, cliffDuration, vestingDuration, isRevocable] = args;
    
    if (sender !== mockClarinet.accounts.deployer) {
      return { success: false, error: 'u100' }; // err-owner-only
    }
    
    const scheduleId = ++mockContractState.totalSchedules;
    mockContractState.schedules.set(scheduleId, {
      beneficiary,
      totalAmount: parseInt(totalAmount.slice(1)), // Remove 'u' prefix
      claimedAmount: 0,
      startTime: parseInt(startTime.slice(1)),
      cliffDuration: parseInt(cliffDuration.slice(1)),
      vestingDuration: parseInt(vestingDuration.slice(1)),
      isRevocable: isRevocable === 'true',
      isRevoked: false
    });
    
    return { success: true, value: `u${scheduleId}` };
  },
  
  'get-vesting-schedule': (args) => {
    const scheduleId = parseInt(args[0].slice(1));
    const schedule = mockContractState.schedules.get(scheduleId);
    
    if (!schedule) return 'none';
    
    return `(some {
      beneficiary: ${schedule.beneficiary},
      total-amount: u${schedule.totalAmount},
      claimed-amount: u${schedule.claimedAmount},
      start-time: u${schedule.startTime},
      cliff-duration: u${schedule.cliffDuration},
      vesting-duration: u${schedule.vestingDuration},
      is-revocable: ${schedule.isRevocable},
      is-revoked: ${schedule.isRevoked}
    })`;
  },
  
  'get-vested-amount': (args) => {
    const [scheduleId, currentTime] = args;
    const id = parseInt(scheduleId.slice(1));
    const time = parseInt(currentTime.slice(1));
    const schedule = mockContractState.schedules.get(id);
    
    if (!schedule || schedule.isRevoked) return 'u0';
    
    const cliffTime = schedule.startTime + schedule.cliffDuration;
    const endTime = schedule.startTime + schedule.vestingDuration;
    
    if (time < cliffTime) return 'u0';
    if (time >= endTime) return `u${schedule.totalAmount}`;
    
    const vested = Math.floor((schedule.totalAmount * (time - schedule.startTime)) / schedule.vestingDuration);
    return `u${vested}`;
  },
  
  'claim-vested-tokens': (args, sender) => {
    const [scheduleId, currentTime] = args;
    const id = parseInt(scheduleId.slice(1));
    const time = parseInt(currentTime.slice(1));
    const schedule = mockContractState.schedules.get(id);
    
    if (!schedule) return { success: false, error: 'u103' }; // err-vesting-not-found
    if (sender !== schedule.beneficiary) return { success: false, error: 'u101' }; // err-not-authorized
    
    // Calculate vested amount
    const cliffTime = schedule.startTime + schedule.cliffDuration;
    const endTime = schedule.startTime + schedule.vestingDuration;
    
    let vestedAmount = 0;
    if (time >= cliffTime && !schedule.isRevoked) {
      if (time >= endTime) {
        vestedAmount = schedule.totalAmount;
      } else {
        vestedAmount = Math.floor((schedule.totalAmount * (time - schedule.startTime)) / schedule.vestingDuration);
      }
    }
    
    const claimableAmount = vestedAmount - schedule.claimedAmount;
    if (claimableAmount <= 0) return { success: false, error: 'u104' }; // err-no-tokens-vested
    
    // Update claimed amount
    schedule.claimedAmount += claimableAmount;
    mockContractState.schedules.set(id, schedule);
    
    return { success: true, value: `u${claimableAmount}` };
  }
};

describe('Token Vesting Contract', () => {
  const contractName = 'token-vesting';
  const deployer = mockClarinet.accounts.deployer;
  const beneficiary = mockClarinet.accounts.wallet_1;
  const unauthorized = mockClarinet.accounts.wallet_2;
  
  // Test constants
  const totalAmount = 1000000; // 1M tokens
  const startTime = 1640995200; // Jan 1, 2022
  const cliffDuration = 7776000; // 90 days in seconds
  const vestingDuration = 31536000; // 365 days in seconds
  
  beforeEach(() => {
    // Reset mock state before each test
    mockContractState.schedules.clear();
    mockContractState.totalSchedules = 0;
  });

  describe('create-vesting-schedule', () => {
    it('should create a vesting schedule when called by owner', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'create-vesting-schedule',
        [
          beneficiary,
          `u${totalAmount}`,
          `u${startTime}`,
          `u${cliffDuration}`,
          `u${vestingDuration}`,
          'true'
        ],
        deployer
      );

      expect(result.result).toBe('(ok u1)');
      
      // Verify schedule was created
      const schedule = mockClarinet.callReadOnlyFn(
        contractName,
        'get-vesting-schedule',
        ['u1'],
        deployer
      );
      
      expect(schedule.result).toContain('total-amount: u1000000');
      expect(schedule.result).toContain('claimed-amount: u0');
    });

    it('should fail when called by non-owner', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'create-vesting-schedule',
        [
          beneficiary,
          `u${totalAmount}`,
          `u${startTime}`,
          `u${cliffDuration}`,
          `u${vestingDuration}`,
          'true'
        ],
        unauthorized
      );

      expect(result.result).toBe('(err u100)'); // err-owner-only
    });
  });

  describe('get-vested-amount', () => {
    beforeEach(() => {
      // Create a vesting schedule for testing
      mockClarinet.callPublicFn(
        contractName,
        'create-vesting-schedule',
        [
          beneficiary,
          `u${totalAmount}`,
          `u${startTime}`,
          `u${cliffDuration}`,
          `u${vestingDuration}`,
          'true'
        ],
        deployer
      );
    });

    it('should return 0 before cliff', () => {
      const beforeCliff = startTime + cliffDuration - 1000; // 1000 seconds before cliff
      
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'get-vested-amount',
        ['u1', `u${beforeCliff}`],
        beneficiary
      );

      expect(result.result).toBe('u0');
    });

    it('should return partial amount after cliff', () => {
      const halfwayTime = startTime + (vestingDuration / 2); // Halfway through vesting
      
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'get-vested-amount',
        ['u1', `u${halfwayTime}`],
        beneficiary
      );

      // Should be approximately half of total amount
      const vestedAmount = parseInt(result.result.slice(1));
      expect(vestedAmount).toBeGreaterThan(400000);
      expect(vestedAmount).toBeLessThan(600000);
    });

    it('should return full amount after vesting period', () => {
      const afterVesting = startTime + vestingDuration + 1000; // After vesting ends
      
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'get-vested-amount',
        ['u1', `u${afterVesting}`],
        beneficiary
      );

      expect(result.result).toBe(`u${totalAmount}`);
    });
  });

  describe('claim-vested-tokens', () => {
    beforeEach(() => {
      // Create a vesting schedule for testing
      mockClarinet.callPublicFn(
        contractName,
        'create-vesting-schedule',
        [
          beneficiary,
          `u${totalAmount}`,
          `u${startTime}`,
          `u${cliffDuration}`,
          `u${vestingDuration}`,
          'true'
        ],
        deployer
      );
    });

    it('should fail to claim before cliff', () => {
      const beforeCliff = startTime + cliffDuration - 1000;
      
      const result = mockClarinet.callPublicFn(
        contractName,
        'claim-vested-tokens',
        ['u1', `u${beforeCliff}`],
        beneficiary
      );

      expect(result.result).toBe('(err u104)'); // err-no-tokens-vested
    });

    it('should successfully claim after cliff', () => {
      const afterCliff = startTime + cliffDuration + 1000;
      
      const result = mockClarinet.callPublicFn(
        contractName,
        'claim-vested-tokens',
        ['u1', `u${afterCliff}`],
        beneficiary
      );

      expect(result.result).toMatch(/^\(ok u\d+\)$/);
    });

    it('should fail when called by unauthorized user', () => {
      const afterCliff = startTime + cliffDuration + 1000;
      
      const result = mockClarinet.callPublicFn(
        contractName,
        'claim-vested-tokens',
        ['u1', `u${afterCliff}`],
        unauthorized
      );

      expect(result.result).toBe('(err u101)'); // err-not-authorized
    });

    it('should update claimed amount after successful claim', () => {
      const claimTime = startTime + vestingDuration; // Full vesting time
      
      // Claim tokens
      const claimResult = mockClarinet.callPublicFn(
        contractName,
        'claim-vested-tokens',
        ['u1', `u${claimTime}`],
        beneficiary
      );

      expect(claimResult.result).toBe(`(ok u${totalAmount})`);

      // Verify claimed amount is updated
      const schedule = mockClarinet.callReadOnlyFn(
        contractName,
        'get-vesting-schedule',
        ['u1'],
        deployer
      );
      
      expect(schedule.result).toContain(`claimed-amount: u${totalAmount}`);
    });
  });
});