//
//  DiscoveryWorker.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/2/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "DiscoveryWorker.h"
#import "Utils.h"
#import "HttpManager.h"
#import "ServerInfoResponse.h"
#import "HttpRequest.h"
#import "AppDelegate.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "VoidLink-Swift.h"

@implementation DiscoveryWorker {
    TemporaryHost* _host;
    NSString* _uniqueId;
    void (^_onHostChanged)(TemporaryHost*);
    VLDiscoveryProbeRace *_activeRace;
}

static const float POLL_RATE = 2.0f; // Poll every 2 seconds
static const NSUInteger DISCOVERY_BATCH_SIZE = 3;

- (id) initWithHost:(TemporaryHost*)host
           uniqueId:(NSString*)uniqueId
     onHostChanged:(void (^)(TemporaryHost*))onHostChanged {
    self = [super init];
    _host = host;
    _uniqueId = uniqueId;
    _onHostChanged = [onHostChanged copy];
    return self;
}

- (TemporaryHost*) getHost {
    return _host;
}

- (void)main {
    while (!self.cancelled) {
        [self discoverHost];
        if (!self.cancelled) {
            [NSThread sleepForTimeInterval:POLL_RATE];
        }
    }
}

- (void)cancel {
    [super cancel];
    VLDiscoveryProbeRace *race;
    @synchronized (self) { race = _activeRace; }
    [race cancel];
}

- (NSArray<NSString *> *)getHostAddressList {
    NSMutableArray<NSString *> *addresses = [NSMutableArray array];
    NSMutableSet<NSString *> *seenEndpoints = [NSMutableSet set];
    NSSet<NSString *> *history = [_host addressPoolSnapshot];
    // Try LAN and the last working address first, followed by the configured
    // endpoints and every remaining address from the history.
    NSArray<NSString *> *preferred = @[_host.localAddress ?: @"", _host.activeAddress ?: @"",
                                       _host.address ?: @"", _host.externalAddress ?: @"",
                                       _host.ipv6Address ?: @""];
    for (NSString *address in [preferred arrayByAddingObjectsFromArray:history.allObjects]) {
#if !TARGET_OS_TV
        if ([[EasyTierNetworkManager shared] isEasyTierAddress:address]) continue;
#endif
        if (address.length == 0) {
            continue;
        }
        NSString *hostName = [Utils addressPortStringToAddress:address];
        if (hostName.length == 0) {
            continue;
        }
        NSString *endpoint = [Utils addressAndPortToAddressPortString:hostName
                                                                port:[Utils addressPortStringToPort:address]];
        if (![seenEndpoints containsObject:endpoint]) {
            [seenEndpoints addObject:endpoint];
            [addresses addObject:address];
        }
    }
    return addresses;
}

- (ServerInfoResponse *)firstResponseInBatch:(NSArray<NSString *> *)addresses
                                       cert:(NSData *)cert
                                    address:(NSString **)workingAddress
                                       race:(VLDiscoveryProbeRace *)race
                                   physical:(BOOL)physical {
    NSMutableArray<HttpManager *> *managers = [NSMutableArray arrayWithCapacity:addresses.count];
    for (NSString *address in addresses) {
        [managers addObject:[[HttpManager alloc] initWithAddress:address httpsPort:0 serverCert:cert]];
    }

    dispatch_block_t cancelRequests = ^{
        for (HttpManager *manager in managers) [manager cancelRequests];
    };
    NSUUID *roundToken = [race addCancellation:cancelRequests physical:physical];
    if (!roundToken || self.cancelled) {
        cancelRequests();
        if (roundToken) [race removeCancellation:roundToken];
        return nil;
    }
#if !TARGET_OS_TV
    VLDiscoveryProbeGate *gate = [[EasyTierNetworkManager shared] discoveryProbeGate];
    NSUUID *gateToken = physical ? nil : [gate beginProbeForHostUUID:_host.uuid cancellation:cancelRequests];
    if (!physical && !gateToken) {
        [race removeCancellation:roundToken];
        return nil;
    }
#endif

    NSObject *lock = [[NSObject alloc] init];
    dispatch_semaphore_t batchFinished = dispatch_semaphore_create(0);
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    __block NSUInteger pending = addresses.count;
    __block ServerInfoResponse *firstResponse = nil;
    __block NSString *firstAddress = nil;

    [managers enumerateObjectsUsingBlock:^(HttpManager *manager, NSUInteger index, BOOL *stop) {
        dispatch_async(queue, ^{
            ServerInfoResponse *response = nil;
            if (!self.cancelled && [race canProbePhysical:physical]) {
                response = [self requestInfoWithManager:manager address:addresses[index]];
            }
            BOOL valid = !self.cancelled && [race canProbePhysical:physical] && response && [self checkResponse:response];
            @synchronized (lock) {
                pending--;
                if (!firstResponse && valid) {
                    firstResponse = response;
                    firstAddress = addresses[index];
                    dispatch_semaphore_signal(batchFinished);
                } else if (!firstResponse && pending == 0) {
                    dispatch_semaphore_signal(batchFinished);
                }
            }
        });
    }];

    // A valid reply ends the batch immediately. Failure requires every reply.
    dispatch_semaphore_wait(batchFinished, DISPATCH_TIME_FOREVER);
    for (HttpManager *manager in managers) {
        [manager cancelRequests];
    }
    [race removeCancellation:roundToken];
    ServerInfoResponse *result;
    NSString *resultAddress;
    @synchronized (lock) {
        result = firstResponse;
        resultAddress = firstAddress;
    }
#if !TARGET_OS_TV
    if (gateToken && ![gate finishProbe:gateToken]) return nil;
#endif
    *workingAddress = resultAddress;
    return result;
}

// Each lane retains the existing batching, retry count and HttpManager timeouts.
// An early ET result does not restart or cancel the physical lane's deadline.
- (void)probeAddresses:(NSArray<NSString *> *)addresses physical:(BOOL)physical
             attempts:(int)attempts race:(VLDiscoveryProbeRace *)race {
    for (int attempt = 0; attempt < attempts && !self.cancelled; attempt++) {
        for (NSUInteger index = 0; index < addresses.count; index += DISCOVERY_BATCH_SIZE) {
            if (self.cancelled || ![race canProbePhysical:physical]) return;
#if !TARGET_OS_TV
            if (!physical && ![[[EasyTierNetworkManager shared] discoveryProbeGate] shouldProbeHostUUID:_host.uuid]) return;
#endif
            NSRange range = NSMakeRange(index, MIN(DISCOVERY_BATCH_SIZE, addresses.count - index));
            NSString *address = nil;
            ServerInfoResponse *response = [self firstResponseInBatch:[addresses subarrayWithRange:range]
                cert:_host.serverCert address:&address race:race physical:physical];
            if (response && !self.cancelled) {
                [race submitResponse:response address:address physical:physical];
                return;
            }
        }
    }
}

- (BOOL)runProbeWithPhysical:(NSArray<NSString *> *)physicalAddresses
                    overlay:(NSArray<NSString *> *)overlayAddresses attempts:(int)attempts {
    VLDiscoveryProbeRace *race = [VLDiscoveryProbeRace new];
    @synchronized (self) { _activeRace = race; }
    if (self.cancelled) [race cancel];
    dispatch_group_t lanes = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    dispatch_group_async(lanes, queue, ^{
        @autoreleasepool {
            [self probeAddresses:physicalAddresses physical:YES attempts:attempts race:race];
            [race finishPhysical:YES];
        }
    });
    dispatch_group_async(lanes, queue, ^{
        @autoreleasepool {
            [self probeAddresses:overlayAddresses physical:NO attempts:attempts race:race];
            [race finishPhysical:NO];
        }
    });
    BOOL received = NO;
    VLDiscoveryProbeResult *result;
    while (!self.cancelled && (result = [race nextResult])) {
#if !TARGET_OS_TV
        // Another mDNS/host worker may already have confirmed a physical route.
        if (!result.physical && [[[EasyTierNetworkManager shared] discoveryProbeGate] isPhysicalOnlineForHostUUID:_host.uuid]) continue;
#endif
        [self applyResponse:result.response address:result.address physical:result.physical];
        received = YES;
        if (result.physical) break;
    }
    [race cancel];
    dispatch_group_wait(lanes, DISPATCH_TIME_FOREVER);
    @synchronized (self) { if (_activeRace == race) _activeRace = nil; }
    return received;
}

- (void)discoverHost {
    NSArray<NSString *> *physicalAddresses = [self getHostAddressList];
    NSArray<NSString *> *overlayAddresses = @[];
    int attempts = _host.state == StateUnknown ? 1 : 2;
#if !TARGET_OS_TV
    EasyTierNetworkManager *et = [EasyTierNetworkManager shared];
    if ([et.discoveryProbeGate isPhysicalOnlineForHostUUID:_host.uuid]) {
        if ([self runProbeWithPhysical:physicalAddresses overlay:@[] attempts:attempts] || self.cancelled) return;
        // A complete physical-only check failed. Reopen both lanes immediately.
        [et setPhysicalOnline:NO forHostUUID:_host.uuid];
    }
    overlayAddresses = [et addressesForHostUUID:_host.uuid];
#endif
    BOOL received = [self runProbeWithPhysical:physicalAddresses overlay:overlayAddresses attempts:attempts];
    if (self.cancelled || received) return;
#if !TARGET_OS_TV
    if ([et.discoveryProbeGate isPhysicalOnlineForHostUUID:_host.uuid]) return;
#endif
    if (_host.state != StateOffline) {
        _host.state = StateOffline;
        if (_onHostChanged) _onHostChanged(_host);
    }
}

- (void)applyResponse:(ServerInfoResponse *)workingResponse address:(NSString *)workingAddress physical:(BOOL)physical {
    if (self.cancelled) return;
#if !TARGET_OS_TV
    if (physical && !_host.usesUSBStreamTunnel) {
        [[EasyTierNetworkManager shared] setPhysicalOnline:YES forHostUUID:[[workingResponse getStringTag:TAG_UNIQUE_ID] trim]];
    }
#endif
    @synchronized (_host) {
#if !TARGET_OS_TV
    if (!physical && ![[[EasyTierNetworkManager shared] discoveryProbeGate] shouldProbeHostUUID:_host.uuid]) return;
#endif
        BOOL receivedResponse = workingResponse != nil;
        BOOL cardContentsChanged = NO;
        if (receivedResponse) {
            NSString *previousAddress = _host.activeAddress;
            NSString *previousName = _host.name;
            NSString *previousMac = _host.mac;
            PairState previousPairState = _host.pairState;
            BOOL previousIsFs = _host.isFs;
#if !TARGET_OS_TV
            if (![previousAddress isEqualToString:workingAddress]) {
                Log(LOG_I, @"[ETDiscovery] event=ROUTE uuid=%@ name=%@ transport=%@ address=%@",
                    _host.uuid, _host.name, [[EasyTierNetworkManager shared] isEasyTierAddress:workingAddress] ? @"easytier" : @"physical", workingAddress);
            }
#endif
            _host.activeAddress = workingAddress;
            [_host rememberAddress:workingAddress];
            [workingResponse populateHost:_host];
#if !TARGET_OS_TV
            if (!physical) {
                NSString *virtualIP = [[EasyTierNetworkManager shared] virtualIPForAddress:workingAddress];
                if (virtualIP.length > 0) _host.virtualIP = virtualIP;
            }
#endif
#if !TARGET_OS_TV
            if ([[EasyTierNetworkManager shared] isEasyTierAddress:workingAddress] && _host.serverCert.length == 0) {
                _host.pairState = PairStateUnpaired;
            }
#endif
            cardContentsChanged = ![previousAddress isEqualToString:workingAddress] || previousPairState != _host.pairState || previousIsFs != _host.isFs ||
                (previousName != _host.name && ![previousName isEqualToString:_host.name]) ||
                (previousMac != _host.mac && ![previousMac isEqualToString:_host.mac]);

            DataManager *dataManager = [[DataManager alloc] init];
            [dataManager updateHost:_host];
        }

        State state = receivedResponse ? StateOnline : StateOffline;
        if (_host.state != state) {
            _host.state = state;
            cardContentsChanged = YES;
        }
        if (cardContentsChanged && _onHostChanged) {
            _onHostChanged(_host);
        }
        if (receivedResponse) {
            Log(LOG_D, @"Received response from: %@\n{\n\t address:%@ \n\t localAddress:%@ \n\t externalAddress:%@ \n\t ipv6Address:%@ \n\t uuid:%@ \n\t mac:%@ \n\t pairState:%d \n\t online:%d \n\t activeAddress:%@ \n}", _host.name, _host.address, _host.localAddress, _host.externalAddress, _host.ipv6Address, _host.uuid, _host.mac, _host.pairState, _host.state, _host.activeAddress);
        }
    } // synchronized host publication
}

- (ServerInfoResponse *)requestInfoWithManager:(HttpManager *)manager address:(NSString *)address {
    ServerInfoResponse *response = [[ServerInfoResponse alloc] init];
    HttpRequest *request = [HttpRequest requestForResponse:response
                                          withUrlRequest:[manager newServerInfoRequest:true]
                                           fallbackError:401 fallbackRequest:[manager newHttpServerInfoRequest]];
    NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
    [manager executeRequestSynchronously:request];
#if !TARGET_OS_TV
    if (!self.cancelled && [[EasyTierNetworkManager shared] isEasyTierAddress:address]) {
        [[EasyTierNetworkManager shared] reportDiscoveryProbeForAddress:address
            success:[self checkResponse:response] status:response.statusCode
            scheme:request.request.URL.scheme ?: @"unknown"
            elapsedMS:(NSInteger)((NSProcessInfo.processInfo.systemUptime - began) * 1000)];
    }
#endif
    return response;
}

- (BOOL) checkResponse:(ServerInfoResponse*)response {
    if ([response isStatusOk]) {
        // If the response is from a different host then do not update this host
        NSString *uuid = [[response getStringTag:TAG_UNIQUE_ID] trim];
        if (uuid.length && (!_host.uuid.length || [uuid caseInsensitiveCompare:_host.uuid] == NSOrderedSame)) {
            return YES;
        } else {
            Log(LOG_I, @"Received response from incorrect host: %@ expected: %@", [response getStringTag:TAG_UNIQUE_ID], _host.uuid);
        }
    }
    return NO;
}

@end
