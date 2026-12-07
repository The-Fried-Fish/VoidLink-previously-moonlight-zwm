//
//  DiscoveryManager.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/1/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "DiscoveryManager.h"
#import "CryptoManager.h"
#import "HttpManager.h"
#import "Utils.h"
#import "AppDelegate.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "VoidLink-Swift.h"
#import "DiscoveryWorker.h"
#import "ServerInfoResponse.h"
#import "IdManager.h"
#import "LocalizationHelper.h"

#include <Limelight.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <netdb.h>

@implementation DiscoveryManager {
    NSMutableArray* _hostQueue;
    NSMutableSet* _pausedHosts;
    id<DiscoveryCallback> _callback;
    MDNSManager* _mdnsMan;
    NSOperationQueue* _opQueue;
    NSString* _uniqueId;
    NSData* _cert;
    BOOL shouldDiscover;
    DataManager* dataMan;
}

- (id)initWithHosts:(NSArray *)hosts andCallback:(id<DiscoveryCallback>)callback {
    self = [super init];
    
    // Using addHostToDiscovery ensures no duplicates
    // will make it into the list from the database
    _callback = callback;
    shouldDiscover = NO;
    _hostQueue = [NSMutableArray array];
    _pausedHosts = [NSMutableSet set];
    for (TemporaryHost* host in hosts)
    {
        [self addHostToDiscovery:host];
    }
    [_callback updateAllHosts:_hostQueue];
    
    _opQueue = [[NSOperationQueue alloc] init];
    _mdnsMan = [[MDNSManager alloc] initWithCallback:self];
    [CryptoManager generateKeyPairUsingSSL];
    _uniqueId = [IdManager getUniqueId];
    _cert = [CryptoManager readCertFromFile];
    DataManager* dataMan = [[DataManager alloc] init];
    return self;
}

+ (BOOL) isAddressLAN:(in_addr_t)addr {
    addr = htonl(addr);
    
    // 10.0.0.0/8
    if ((addr & 0xFF000000) == 0x0A000000) {
        return YES;
    }
    // 172.16.0.0/12
    else if ((addr & 0xFFF00000) == 0xAC100000) {
        return YES;
    }
    // 192.168.0.0/16
    else if ((addr & 0xFFFF0000) == 0xC0A80000) {
        return YES;
    }
    // 169.254.0.0/16
    else if ((addr & 0xFFFF0000) == 0xA9FE0000) {
        return YES;
    }
    // 100.64.0.0/10 - RFC6598 official CGN address (shouldn't see this in a LAN)
    else if ((addr & 0xFFC00000) == 0x64400000) {
        return YES;
    }
    
    return NO;
}

// This ensures that only RFC 1918 IPv4 addresses can be passed to
// the Add PC dialog. This is required to comply with Apple App Store
// Guideline 4.2.7a.
+ (BOOL) isProhibitedAddress:(NSString*)address {
//#ifdef ENABLE_APP_STORE_RESTRICTIONS
    struct addrinfo hints;
    struct addrinfo* result;
    int err;
    
    // We're explicitly using AF_INET here because we don't want to
    // ever receive a synthesized IPv6 address here, even on NAT64.
    // IPv6 addresses are not restricted here because we cannot easily
    // tell whether they are local or not.
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    err = getaddrinfo([address UTF8String], NULL, &hints, &result);
    if (err != 0 || result == NULL) {
        Log(LOG_W, @"getaddrinfo(%@) failed: %d", address, err);
        return NO;
    }
    
    if (result->ai_family != AF_INET) {
        // This should never happen due to our hints
        assert(result->ai_family == AF_INET);
        Log(LOG_W, @"Unexpected address family: %d", result->ai_family);
        freeaddrinfo(result);
        return NO;
    }
    
    BOOL ret = ![DiscoveryManager isAddressLAN:((struct sockaddr_in*)result->ai_addr)->sin_addr.s_addr];
    //BOOL ret = NO;
    freeaddrinfo(result);
    
   // NSLog(@"IP Check, is prohibited: %d", ret);

    return NO;
//#else
//    return NO;
//#endif
}

- (ServerInfoResponse*) getServerInfoResponseForAddress:(NSString*)address {
    HttpManager* hMan = [[HttpManager alloc] initWithAddress:address httpsPort:0 serverCert:nil];
    ServerInfoResponse* serverInfoResponse = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResponse withUrlRequest:[hMan newServerInfoRequest:false] fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
    return serverInfoResponse;
}

- (void) discoverHost:(NSString *)hostAddress withCallback:(void (^)(TemporaryHost *, NSString*))callback {
    BOOL prohibitedAddress = [DiscoveryManager isProhibitedAddress:hostAddress];
    NSString* prohibitedAddressMessage = [LocalizationHelper localizedStringForKey: @""]; // this is actually deprecated since i cancel the IP limitation
    ServerInfoResponse* serverInfoResponse = [self getServerInfoResponseForAddress:hostAddress];
    
    TemporaryHost* host = nil;
    if ([serverInfoResponse isStatusOk]) {
        host = [[TemporaryHost alloc] init];
        host.activeAddress = host.address = hostAddress;
        [host rememberAddress:hostAddress];
        host.state = StateOnline;
        [serverInfoResponse populateHost:host];
        
        // Check if this is a new PC
        if (![self getHostInDiscovery:host.uuid]) {
            // Enforce LAN restriction for App Store Guideline 4.2.7a
            if ([DiscoveryManager isProhibitedAddress:hostAddress]) {
                // We have a prohibited address. This might be because the user specified their WAN address
                // instead of their LAN address. If that's the case, we'll try their LAN address and if we
                // can reach it through that address, we'll allow it.
                ServerInfoResponse* lanInfo = [self getServerInfoResponseForAddress:host.localAddress];
                if ([lanInfo isStatusOk]) {
                    TemporaryHost* lanHost = [[TemporaryHost alloc] init];
                    [lanInfo populateHost:lanHost];
                    
                    if (![lanHost.uuid isEqualToString:host.uuid]) {
                        // This is a different host, so it's prohibited
                        prohibitedAddress = YES;
                    }
                    else {
                        // This is the same host that is reachable on the LAN
                        prohibitedAddress = NO;
                    }
                }
                else {
                    // LAN request failed, so it's a prohibited address
                    prohibitedAddress = YES;
                }
            }
            else {
                // It's an RFC 1918 IPv4 address or IPv6 address which counts as LAN
                prohibitedAddress = NO;
            }
            
            if (prohibitedAddress) {
                callback(nil, prohibitedAddressMessage);
                return;
            }
            else if ([DiscoveryManager isAddressLAN:inet_addr([hostAddress UTF8String])]) {
                // Don't send a STUN request if we're connected to a VPN. We'll likely get the VPN
                // gateway's external address rather than the external address of the LAN.
                if (![Utils isActiveNetworkVPN]) {
                    // This host was discovered over a permissible LAN address, so we can update our
                    // external address for this host.
                    struct in_addr wanAddr;
                    int err = LiFindExternalAddressIP4("stun.moonlight-stream.org", 3478, &wanAddr.s_addr);
                    if (err == 0) {
                        char addrStr[INET_ADDRSTRLEN];
                        inet_ntop(AF_INET, &wanAddr, addrStr, sizeof(addrStr));
                        host.externalAddress = [NSString stringWithFormat: @"%s", addrStr];
                    }
                }
            }
        }
        
        if (![self addHostToDiscovery:host]) {
            callback(nil, [LocalizationHelper localizedStringForKey:@"Host information updated"]);
        } else {
            callback(host, nil);
        }
    } else if (!prohibitedAddress) {
        callback(nil, [LocalizationHelper localizedStringForKey:@"Manual_Add_Host_Fail"]);
    } else {
        callback(nil, prohibitedAddressMessage);
    }
}

- (void) resetDiscoveryState {
    // Allow us to rediscover hosts that were already found before
    [_mdnsMan forgetHosts];
}

- (void) startDiscovery {
    if (shouldDiscover) {
        return;
    }
    
    Log(LOG_I, @"Starting discovery");
    shouldDiscover = YES;
#if !TARGET_OS_TV
    [[EasyTierNetworkManager shared] setDiscoveryActive:YES];
#endif
    [_mdnsMan searchForHosts];
    
    @synchronized (_hostQueue) {
        for (TemporaryHost* host in _hostQueue) {
            if (![_pausedHosts containsObject:host]) {
                [_opQueue addOperation:[self createWorkerForHost:host]];
            }
        }
    }
}

- (void) stopDiscovery {
    if (!shouldDiscover) {
        return;
    }
    
    Log(LOG_I, @"Stopping discovery");
    shouldDiscover = NO;
#if !TARGET_OS_TV
    [[EasyTierNetworkManager shared] setDiscoveryActive:NO];
#endif
    [_mdnsMan stopSearching];
    [_opQueue cancelAllOperations];
}

- (void) stopDiscoveryBlocking {
    Log(LOG_I, @"Stopping discovery and waiting for workers to stop");
#if !TARGET_OS_TV
    [[EasyTierNetworkManager shared] setDiscoveryActive:NO];
#endif
    
    if (shouldDiscover) {
        shouldDiscover = NO;
        [_mdnsMan stopSearching];
        [_opQueue cancelAllOperations];
    }
    
    // Ensure we always wait, just in case discovery
    // was stopped already but in an async manner that
    // left operations in progress.
    [_opQueue waitUntilAllOperationsAreFinished];
    
    Log(LOG_I, @"All discovery workers stopped");
}

- (BOOL) addHostToDiscovery:(TemporaryHost *)host {
    if (host.uuid.length == 0) {
        return NO;
    }
    
#if !TARGET_OS_TV
    if (host.state == StateOnline && host.activeAddress.length && !host.usesUSBStreamTunnel &&
        ![[EasyTierNetworkManager shared] isEasyTierAddress:host.activeAddress]) {
        [[EasyTierNetworkManager shared] setPhysicalOnline:YES forHostUUID:host.uuid];
    }
#endif
    TemporaryHost *existingHost = [self getHostInDiscovery:host.uuid];
    if (existingHost != nil) {
        @synchronized (existingHost) {
            // NB: Our logic here depends on the fact that we never propagate
            // the entire TemporaryHost to existingHost. In particular, when mDNS
            // discovers a PC and we poll it, we will do so over HTTP which will
            // not have accurate pair state. The fields explicitly copied below
            // are accurate though.
        
            // An ET HTTP probe carries remote network metadata, not a replacement
            // for already known and usable physical endpoints or pairing identity.
#if !TARGET_OS_TV
            BOOL incomingET = [[EasyTierNetworkManager shared] isEasyTierAddress:host.activeAddress];
            if (incomingET && ![[[EasyTierNetworkManager shared] discoveryProbeGate] shouldProbeHostUUID:host.uuid]) return NO;
#else
            BOOL incomingET = NO;
#endif
            if (host.virtualIP.length > 0) existingHost.virtualIP = host.virtualIP;
            if (host.address != nil && (!incomingET || existingHost.address.length == 0)) existingHost.address = host.address;
            if (host.localAddress != nil && (!incomingET || existingHost.localAddress.length == 0)) existingHost.localAddress = host.localAddress;
            if (host.ipv6Address != nil && (!incomingET || existingHost.ipv6Address.length == 0)) existingHost.ipv6Address = host.ipv6Address;
            if (host.externalAddress != nil && (!incomingET || existingHost.externalAddress.length == 0)) existingHost.externalAddress = host.externalAddress;
#if !TARGET_OS_TV
            BOOL keepPhysical = incomingET && [[[EasyTierNetworkManager shared] discoveryProbeGate] isPhysicalOnlineForHostUUID:existingHost.uuid] && existingHost.activeAddress.length &&
                ![[EasyTierNetworkManager shared] isEasyTierAddress:existingHost.activeAddress];
            if (!keepPhysical) existingHost.activeAddress = host.activeAddress;
#else
            existingHost.activeAddress = host.activeAddress;
#endif
            BOOL foundationIdentityChanged = existingHost.isFs != host.isFs;
            existingHost.isFs = host.isFs;
            [existingHost rememberAddress:host.activeAddress];
            if (existingHost.state != host.state || foundationIdentityChanged) {
                existingHost.state = host.state;
                [_callback hostCardContentsDidChange:existingHost];
            }
            return NO; // returning a "NO" here means Updating addresses of existing host
        }
    }
    else {
        @synchronized (_hostQueue) {
            // Physical and ET discovery may finish concurrently for a new UUID.
            // Recheck while inserting so the host is never added twice.
            if (![self getHostInDiscovery:host.uuid]) {
                [_hostQueue addObject:host];
                if (shouldDiscover) [_opQueue addOperation:[self createWorkerForHost:host]];
                return YES;
            }
        }
        return [self addHostToDiscovery:host];
    }
}

- (void) ingestEasyTierHost:(TemporaryHost *)host {
    // Keep validated ET metadata even when physical discovery owns the route.
    // This never changes online state, activeAddress or the selected transport.
    TemporaryHost *knownHost = [self getHostInDiscovery:host.uuid];
    if (knownHost && host.virtualIP.length > 0) {
        BOOL changed = NO;
        @synchronized (knownHost) {
            changed = ![knownHost.virtualIP isEqualToString:host.virtualIP];
            knownHost.virtualIP = host.virtualIP;
        }
        if (changed) [[[DataManager alloc] init] updateHost:knownHost];
    }
    // The coordinator already validated Sunshine metadata and attached the ET
    // endpoint to its UUID. Reuse the same merge, worker and UI callbacks.
#if !TARGET_OS_TV
    if (![[[EasyTierNetworkManager shared] discoveryProbeGate] shouldProbeHostUUID:host.uuid]) return;
#endif
    BOOL added = [self addHostToDiscovery:host];
    TemporaryHost *merged = [self getHostInDiscovery:host.uuid];
    if (merged) {
#if !TARGET_OS_TV
        NSLog(@"[ETDiscovery] event=SELECTED_ROUTE name=%@ uuid=%@ transport=%@ address=%@",
            merged.name, merged.uuid, [[EasyTierNetworkManager shared] isEasyTierAddress:merged.activeAddress] ? @"easytier" : @"physical", merged.activeAddress);
#endif
        [[[DataManager alloc] init] updateHost:merged];
        [_callback hostCardContentsDidChange:merged];
    }
    if (added) {
        @synchronized (_hostQueue) { [_callback updateAllHosts:[_hostQueue copy]]; }
    }
}

- (void) removeHostFromDiscovery:(TemporaryHost *)host {
    @synchronized (_hostQueue) {
        for (DiscoveryWorker* worker in [_opQueue operations]) {
            if ([worker getHost] == host) {
                [worker cancel];
            }
        }
        
        [_hostQueue removeObject:host];
        [_pausedHosts removeObject:host];
    }
}

- (void) pauseDiscoveryForHost:(TemporaryHost *)host {
#if !TARGET_OS_TV
    [[EasyTierNetworkManager shared] setDiscoveryPaused:YES forHostUUID:host.uuid];
#endif
    @synchronized (_hostQueue) {
        // Stop any worker for the host
        for (DiscoveryWorker* worker in [_opQueue operations]) {
            if ([worker getHost] == host) {
                [worker cancel];
            }
        }
        
        // Add it to the paused hosts list
        [_pausedHosts addObject:host];
    }
}

- (void) resumeDiscoveryForHost:(TemporaryHost *)host {
#if !TARGET_OS_TV
    [[EasyTierNetworkManager shared] setDiscoveryPaused:NO forHostUUID:host.uuid];
#endif
    @synchronized (_hostQueue) {
        // Remove it from the paused hosts list
        [_pausedHosts removeObject:host];
        
        // Start discovery again
        if (shouldDiscover) {
            [_opQueue addOperation:[self createWorkerForHost:host]];
        }
    }
}

// Override from MDNSCallback - called in a worker thread
- (void)updateHost:(TemporaryHost*)host {
    // Discover the hosts before adding to eliminate duplicates
    Log(LOG_D, @"Found host through MDNS: %@:", host.name);
    // Since this is on a background thread, we do not need to use the opQueue
    DiscoveryWorker* worker = [[DiscoveryWorker alloc] initWithHost:host uniqueId:_uniqueId onHostChanged:nil];
    [worker discoverHost];
    if ([self addHostToDiscovery:host]) {
        Log(LOG_I, @"Found new host through MDNS: %@:", host.name);
        @synchronized (_hostQueue) {
            [_callback updateAllHosts:_hostQueue];
        }
    } else {
        Log(LOG_D, @"Found existing host through MDNS: %@", host.name);
    }
}

- (TemporaryHost*) getHostInDiscovery:(NSString*)uuidString {
    @synchronized (_hostQueue) {
        for (TemporaryHost* discoveredHost in _hostQueue) {
            if (discoveredHost.uuid.length > 0 && [discoveredHost.uuid caseInsensitiveCompare:uuidString] == NSOrderedSame) {
                return discoveredHost;
            }
        }
    }
    return nil;
}

- (NSOperation*) createWorkerForHost:(TemporaryHost*)host {
    __weak id<DiscoveryCallback> callback = _callback;
    return [[DiscoveryWorker alloc] initWithHost:host uniqueId:_uniqueId onHostChanged:^(TemporaryHost* changedHost) {
        [callback hostCardContentsDidChange:changedHost];
    }];
}

@end
