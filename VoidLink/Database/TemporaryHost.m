//
//  TemporaryHost.m
//  Moonlight
//
//  Created by Cameron Gutman on 12/1/15.
//  Copyright © 2015 Moonlight Stream. All rights reserved.
//
//  Modified by True砖家 since 2024.8.3
//  Copyright © 2024 True砖家 @ Bilibili. All rights reserved.
//

#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "VoidLink-Swift.h"

@implementation TemporaryHost {
    NSMutableSet<NSString *> *_activeAddressPool;
}

- (id) init {
    self = [super init];
    self.appList = [[NSMutableSet alloc] init];
    _activeAddressPool = [NSMutableSet set];
    self.currentGame = @"0";
    self.state = StateUnknown;
    self.customResolutions = @[];
    self.selectedResolutionIndex = -1;
    
    return self;
}

- (id) initFromHost:(Host*)host {
    self = [self init];
    
    self.address = host.address;
    
    NSSet *classes = [NSSet setWithObjects: [NSMutableSet class], [NSString class], nil];
    NSError *error = nil;
    if (host.activeAddressPool) {
        NSSet<NSString *> *savedAddresses = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                                              fromData:host.activeAddressPool
                                                                                 error:&error];
        if (savedAddresses) {
            [_activeAddressPool unionSet:savedAddresses];
        }
    }

    self.externalAddress = host.externalAddress;
    self.localAddress = host.localAddress;
    self.ipv6Address = host.ipv6Address;
    self.virtualIP = host.virtualIP;
    if(!(host.mac == nil || [host.mac isEqualToString:@"00:00:00:00:00:00"])) self.mac = host.mac; // try to fix invalid mac happens in some cases
    self.name = host.name;
    self.uuid = host.uuid;
    self.controllerNavigationHighlightedAppID = host.controllerNavigationHighlightedAppID;
    self.serverCodecModeSupport = host.serverCodecModeSupport;
    self.serverCert = host.serverCert;
    self.isFs = host.isFs.boolValue;
    self.customResolutions = [PublicUtils customResolutionsFromData:host.customResolutions];
    NSInteger selectedIndex = host.selectedResolutionIndex ? host.selectedResolutionIndex.integerValue : -1;
    self.selectedResolutionIndex = selectedIndex >= 0 && selectedIndex < self.customResolutions.count ? selectedIndex : -1;
    
    // Older clients stored a non-URL-escaped IPv6 string. Try to detect that and fix it up.
    if (![self.ipv6Address containsString:@"["]) {
        self.ipv6Address = [Utils addressAndPortToAddressPortString:self.ipv6Address port:47989];
    }
    
    // Ensure we don't use a stale cached pair state if we haven't pinned the cert yet
    self.pairState = host.serverCert ? [host.pairState intValue] : PairStateUnpaired;
    
    NSMutableSet *appList = [[NSMutableSet alloc] init];

    for (App* app in host.appList) {
        TemporaryApp *tempApp = [[TemporaryApp alloc] initFromApp:app withTempHost:self];
        [appList addObject:tempApp];
    }
    
    self.appList = appList;
    
    return self;
}

- (void)rememberAddress:(NSString *)address {
#if !TARGET_OS_TV
    // ET loopback ports are runtime allocations, never persistent host addresses.
    if ([[EasyTierNetworkManager shared] isEasyTierAddress:address]) return;
#endif
    if (address.length > 0) {
        @synchronized (_activeAddressPool) {
            [_activeAddressPool addObject:address];
        }
    }
}

- (NSSet<NSString *> *)addressPoolSnapshot {
    @synchronized (_activeAddressPool) {
        return [_activeAddressPool copy];
    }
}

- (void)updateAddressPoolAdding:(NSSet<NSString *> *)added removing:(NSSet<NSString *> *)removed {
    @synchronized (_activeAddressPool) {
        NSMutableSet<NSString *> *removedIPs = [NSMutableSet set];
        for (NSString *address in removed) {
            NSString *ip = [Utils addressPortStringToAddress:address];
            if (ip.length > 0) [removedIPs addObject:ip.lowercaseString];
        }
        for (NSString *address in [_activeAddressPool copy]) {
            NSString *ip = [Utils addressPortStringToAddress:address];
            if (ip.length > 0 && [removedIPs containsObject:ip.lowercaseString] && ![self isActiveAddress:address]) {
                [_activeAddressPool removeObject:address];
            }
        }
        [_activeAddressPool unionSet:added];
        if (self.activeAddress.length > 0) [_activeAddressPool addObject:self.activeAddress];
    }
}

- (NSSet<NSString *> *)addressPoolDisplaySnapshot {
    NSSet<NSString *> *pool = [self addressPoolSnapshot];
    NSMutableSet<NSString *> *visible = [NSMutableSet set];
    for (NSString *address in pool) {
        NSString *ip = [Utils addressPortStringToAddress:address];
        if (ip.length > 0) [visible addObject:ip.lowercaseString];
    }
    return [visible copy];
}

- (BOOL)isActiveAddress:(NSString *)address {
    NSString *active = self.activeAddress;
    if (active.length == 0 || address.length == 0) return NO;
    NSString *activeHost = [Utils addressPortStringToAddress:active];
    NSString *candidateHost = [Utils addressPortStringToAddress:address];
    return activeHost.length > 0 && candidateHost.length > 0 &&
        [activeHost caseInsensitiveCompare:candidateHost] == NSOrderedSame;
}

- (void) propagateChangesToParent:(Host*)parentHost { // update persisted host data
    parentHost.isFs = @(self.isFs);
    // A physical-only discovery result must not erase a learned ET address.
    if (self.virtualIP.length > 0) {
        parentHost.virtualIP = self.virtualIP;
    }
    if (self.usesUSBStreamTunnel) {
        parentHost.name = self.name;
        parentHost.uuid = self.uuid;
        parentHost.serverCert = self.serverCert;
        parentHost.pairState = @(self.pairState);
        parentHost.serverCodecModeSupport = self.serverCodecModeSupport;
        return;
    }
    // Avoid overwriting existing data with nil if
    // we don't have everything populated in the temporary
    // host.
    if (self.address != nil) {
        parentHost.address = self.address;
    }
    if (self.externalAddress != nil) {
        parentHost.externalAddress = self.externalAddress;
    }
    if (self.localAddress != nil) {
        parentHost.localAddress = self.localAddress;
    }
    if (self.ipv6Address != nil) {
        parentHost.ipv6Address = self.ipv6Address;
    }
    
    NSSet<NSString *> *addresses = [self addressPoolSnapshot];
    if (addresses.count > 0) {
        NSError *error;
        NSData *archivedAddresses = [NSKeyedArchiver archivedDataWithRootObject:[addresses mutableCopy]
                                                        requiringSecureCoding:YES error:&error];
        if (archivedAddresses) {
            parentHost.activeAddressPool = archivedAddresses;
        }
    }

    // try to fix invalid mac happens in some cases
    // 添加主机crash问题重点关注
    if (!(self.mac == nil || [self.mac isEqualToString:@"00:00:00:00:00:00"])) parentHost.mac = self.mac;
    if (self.serverCert != nil) {
        parentHost.serverCert = self.serverCert;
    }
    parentHost.name = self.name;
    parentHost.uuid = self.uuid;
    parentHost.controllerNavigationHighlightedAppID = self.controllerNavigationHighlightedAppID;
    parentHost.serverCodecModeSupport = self.serverCodecModeSupport;
    parentHost.pairState = [NSNumber numberWithInt:self.pairState];
}

- (NSComparisonResult)compareName:(TemporaryHost *)other {
    return [self.name caseInsensitiveCompare:other.name];
}

- (NSUInteger)hash {
    return [self.uuid hash];
}

- (BOOL)isEqual:(id)object {
    if (self == object) {
        return YES;
    }
    
    if (![object isKindOfClass:[self class]]) {
        return NO;
    }
    
    return [self.uuid isEqualToString:((Host*)object).uuid];
}

@end
