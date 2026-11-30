import "../testEnvironment";
import * as assert from "assert";
import {createHash} from "crypto";
import * as admin from "firebase-admin";
import {
  beginLocalOrderCaptureCore,
  discardLocalOrderCaptureCore,
  markLocalOrderCaptureChangedCore,
  resolveLocalOrderCaptureSubmissionCore,
  resolveStaleLocalOrderCaptureCore,
  submitLocalOrderCaptureCore,
} from "../index";

const db = admin.firestore();
const restaurantId = "local-capture-test";
const branchId = "branch-a";
const orderId = "order-a";
const uid = "device-a";
const employeeId = "waiter-a";
const root = db.collection("restaurants").doc(restaurantId);

describe("submitLocalOrderCapture transaction", () => {
  beforeEach(async () => {
    await db.recursiveDelete(root);
    await seedBase();
  });

  it("writes item, totals, batch, and marker atomically", async () => {
    await root.collection("products").doc("taco").update({price: 12});
    const request = requestFor("submission-a", [line("line-a", 3, 12)]);
    const result = await submitLocalOrderCaptureCore(db, request, context()) as Record<string, unknown>;
    const order = await root.collection("orders").doc(orderId).get();
    const items = await root.collection("orders").doc(orderId).collection("items").get();
    const batches = await root.collection("orders").doc(orderId).collection("kitchenBatches").get();
    const marker = await root.collection("activityLog").doc("capture_submission_submission-a").get();
    assert.equal(result.acceptedQty, 3);
    assert.equal(result.sentCount, 1);
    assert.equal(order.data()?.total, 36);
    assert.equal(order.data()?.pendingTotal, 36);
    assert.equal(order.data()?.status, "sent");
    assert.equal(items.size, 1);
    assert.equal(items.docs[0].data().qty, 3);
    assert.equal(items.docs[0].data().kitchenStatus, "sent");
    assert.equal(batches.size, 1);
    assert.equal(marker.exists, true);
  });

  it("registers a durable server capture session idempotently before local edits", async () => {
    const begin = {restaurantId, branchId, orderId, captureSessionId: "capture-session-a"};
    const first = await beginLocalOrderCaptureCore(db, begin, context()) as Record<string, unknown>;
    const retry = await beginLocalOrderCaptureCore(db, begin, context()) as Record<string, unknown>;
    const order = (await root.collection("orders").doc(orderId).get()).data()!;
    const session = (await root.collection("orders").doc(orderId).collection("captureSessions").doc("capture-session-a").get()).data()!;
    assert.equal(first.alreadyRegistered, false);
    assert.equal(retry.alreadyRegistered, true);
    assert.equal(order.pendingCaptureCount, 1);
    assert.equal(order.captureCoordinatorRevision, 1);
    assert.equal(session.state, "pending");
    assert.equal(session.createdBy, uid);
    assert.equal(Object.keys(session).some((key) => /product|price|amount|qty/i.test(key)), false);
  });

  it("rejects capture begin after an order becomes terminal", async () => {
    await root.collection("orders").doc(orderId).update({status: "paid", paymentStatus: "paid"});
    await assert.rejects(
      () => beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "capture-terminal"}, context()),
      /failed-precondition|pagada o cancelada/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount ?? 0, 0);
  });

  it("only submission for its own generation resolves one pending slot", async () => {
    await root.collection("devices").doc("device-b").set({active: true, restaurantId, branchId, branchName: "Sucursal A", employeeId: "waiter-b"});
    await root.collection("employees").doc("waiter-b").set({name: "Mesero B", active: true, canTakeOrders: true});
    const secondContext = {auth: {uid: "device-b"}, app: {appId: "emulator"}};
    await beginAndMarkCapture("session-a", context());
    await beginAndMarkCapture("session-b", secondContext);
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 2);

    const firstRequest = {...requestFor("submission-session-a", [line("line-session-a", 1, 10)]), captureSessionId: "session-a"};
    await submitLocalOrderCaptureCore(db, firstRequest, context());
    const afterA = (await root.collection("orders").doc(orderId).get()).data()!;
    assert.equal(afterA.pendingCaptureCount, 1);
    assert.equal((await root.collection("orders").doc(orderId).collection("captureSessions").doc("session-b").get()).data()?.state, "pending");
    // Replaying the frozen submission returns its marker and cannot decrement
    // the other device's generation.
    await submitLocalOrderCaptureCore(db, firstRequest, context());
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 1);

    const secondLine = {...line("line-session-b", 1, 10), deviceUid: "device-b", employeeId: "waiter-b", employeeName: "Mesero B"};
    await submitLocalOrderCaptureCore(
      db,
      {...requestFor("submission-session-b", [secondLine]), captureSessionId: "session-b"},
      secondContext,
    );
    const [finalOrder, items, batches] = await Promise.all([
      root.collection("orders").doc(orderId).get(),
      root.collection("orders").doc(orderId).collection("items").get(),
      root.collection("orders").doc(orderId).collection("kitchenBatches").get(),
    ]);
    assert.equal(finalOrder.data()?.pendingCaptureCount, 0);
    assert.equal(items.size, 2);
    assert.equal(items.docs.reduce((sum, item) => sum + Number(item.data().qty), 0), 2);
    assert.equal(batches.size, 2);
  });

  it("supports interleaved tablet submissions while another device has an unsent second round", async () => {
    await root.collection("products").doc("taco").update({price: 30});
    await root.collection("products").doc("soda").set({
      name: "Refresco", categoryName: "Bebidas", active: true,
      sendToKitchen: false, affectsKitchenStock: false, price: 25,
    });
    await root.collection("products").doc("dessert").set({
      name: "Jericalla", categoryName: "Postres", active: true,
      sendToKitchen: false, affectsKitchenStock: false, price: 25,
    });
    await root.collection("devices").doc("device-b").set({active: true, restaurantId, branchId, branchName: "Sucursal A", employeeId: "waiter-b"});
    await root.collection("employees").doc("waiter-b").set({name: "Mesero B", active: true, canTakeOrders: true});
    const tabletB = {auth: {uid: "device-b"}, app: {appId: "emulator"}};

    await beginAndMarkCapture("round-one-a", context());
    const fiveTacos = line("line-five-tacos", 5, 30);
    const firstSoda = {...line("line-soda-a", 1, 25), productId: "soda", productName: "Refresco", categoryId: "drinks", categoryName: "Bebidas", sendToKitchen: false};
    await submitLocalOrderCaptureCore(
      db,
      {...requestFor("submission-round-one-a", [fiveTacos, firstSoda]), captureSessionId: "round-one-a"},
      context(),
    );
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.total, 175);

    // Tablet A stores a dessert locally; only the remote metadata lock exists.
    await beginAndMarkCapture("round-two-a", context());
    await beginAndMarkCapture("round-two-b", tabletB);
    const secondSoda = {...line("line-soda-b", 1, 25), productId: "soda", productName: "Refresco", categoryId: "drinks", categoryName: "Bebidas", sendToKitchen: false, deviceUid: "device-b", employeeId: "waiter-b", employeeName: "Mesero B"};
    await submitLocalOrderCaptureCore(
      db,
      {...requestFor("submission-round-two-b", [secondSoda]), captureSessionId: "round-two-b"},
      tabletB,
    );
    const afterTabletB = (await root.collection("orders").doc(orderId).get()).data()!;
    assert.equal(afterTabletB.total, 200);
    assert.equal(afterTabletB.pendingCaptureCount, 1);

    const jericalla = {...line("line-jericalla", 1, 25), productId: "dessert", productName: "Jericalla", categoryId: "dessert", categoryName: "Postres", sendToKitchen: false};
    const finalResult = await submitLocalOrderCaptureCore(
      db,
      {...requestFor("submission-round-two-a", [jericalla]), captureSessionId: "round-two-a"},
      context(),
    ) as Record<string, unknown>;
    const [finalOrder, items, batches] = await Promise.all([
      root.collection("orders").doc(orderId).get(),
      root.collection("orders").doc(orderId).collection("items").get(),
      root.collection("orders").doc(orderId).collection("kitchenBatches").get(),
    ]);
    assert.equal(finalOrder.data()?.total, 225);
    assert.equal(finalOrder.data()?.pendingTotal, 225);
    assert.equal(finalOrder.data()?.pendingCaptureCount, 0);
    assert.equal(items.size, 4);
    assert.equal(items.docs.reduce((sum, item) => sum + Number(item.data().qty), 0), 8);
    assert.equal(batches.size, 1);
    assert.equal(batches.docs[0].data().itemCount, 1);
    assert.equal(
      items.docs.filter((item) => item.data().sendToKitchen === true)
        .reduce((sum, item) => sum + Number(item.data().qty), 0),
      5,
    );
    assert.equal(finalResult.sentCount, 0);
  });

  it("refuses a legacy send while a remote generation is pending", async () => {
    await beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "session-pending"}, context());
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("legacy-during-pending", [line("line-legacy", 1, 10)]), context()),
      /failed-precondition|capturas pendientes/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 1);
  });

  it("requires a server mutation marker before accepting a session-bound submit", async () => {
    const captureSessionId = "session-must-mark";
    await beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId}, context());
    const request = {...requestFor("submission-must-mark", [line("line-must-mark", 1, 10)]), captureSessionId};
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, request, context()),
      /failed-precondition|marcarse antes/i,
    );
    const orderAfterReject = (await root.collection("orders").doc(orderId).get()).data()!;
    assert.equal(orderAfterReject.pendingCaptureCount, 1);
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
    await markLocalOrderCaptureChangedCore(db, {restaurantId, branchId, orderId, captureSessionId}, context());
    const result = await submitLocalOrderCaptureCore(db, request, context()) as Record<string, unknown>;
    assert.equal(result.acceptedQty, 1);
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 0);
  });

  it("allows owner discard only with explicit empty confirmation and audits it", async () => {
    await beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "session-empty"}, context());
    await assert.rejects(
      () => discardLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "session-empty", emptyConfirmed: false, reason: "empty"}, context()),
      /invalid-argument|Confirma/i,
    );
    const result = await discardLocalOrderCaptureCore(
      db,
      {restaurantId, branchId, orderId, captureSessionId: "session-empty", emptyConfirmed: true, reason: "Verificado vacio por empleado"},
      context(),
    ) as Record<string, unknown>;
    assert.equal(result.state, "resolved");
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 0);
    assert.equal((await root.collection("activityLog").doc("capture_session_discard_session-empty").get()).exists, true);
  });

  it("does not allow owner discard after the server marked local changes", async () => {
    const captureSessionId = "session-with-local-changes";
    await beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId}, context());
    await markLocalOrderCaptureChangedCore(db, {restaurantId, branchId, orderId, captureSessionId}, context());
    await assert.rejects(
      () => discardLocalOrderCaptureCore(
        db,
        {restaurantId, branchId, orderId, captureSessionId, emptyConfirmed: true, reason: "Se confirma que esta vacia"},
        context(),
      ),
      /failed-precondition|envio cuyo resultado/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 1);
    assert.equal((await root.collection("orders").doc(orderId).collection("captureSessions").doc(captureSessionId).get()).data()?.state, "pending");
  });

  it("requires an authorized administrator and records stale-session resolution", async () => {
    await beginLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "session-stale"}, context());
    await assert.rejects(
      () => resolveStaleLocalOrderCaptureCore(db, {restaurantId, branchId, orderId, captureSessionId: "session-stale", reason: "A detailed reason for recovery"}, context()),
      /permission-denied|autorizacion administrativa/i,
    );
    await root.collection("devices").doc("admin-device").set({active: true, restaurantId, branchId, employeeId: "admin"});
    await root.collection("employees").doc("admin").set({name: "Admin", active: true, canViewAdmin: true});
    const result = await resolveStaleLocalOrderCaptureCore(
      db,
      {restaurantId, branchId, orderId, captureSessionId: "session-stale", reason: "Se verifico con el equipo que no hay resultado recuperable"},
      {auth: {uid: "admin-device"}, app: {appId: "emulator"}},
    ) as Record<string, unknown>;
    assert.equal(result.state, "resolved");
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.pendingCaptureCount, 0);
    assert.equal((await root.collection("activityLog").doc("capture_session_admin_resolution_session-stale").get()).data()?.eventType, "local_capture_admin_resolved");
  });

  it("admin cannot resolve a pending capture from another branch", async () => {
    await root.collection("devices").doc("admin-device").set({active: true, restaurantId, branchId, employeeId: "admin"});
    await root.collection("employees").doc("admin").set({name: "Admin", active: true, canViewAdmin: true});
    await root.collection("orders").doc("foreign-order").set({
      restaurantId, branchId: "branch-b", status: "open", paymentStatus: "pending",
      pendingCaptureCount: 1, captureRevision: 1, captureCoordinatorRevision: 1,
    });
    await root.collection("orders").doc("foreign-order").collection("captureSessions").doc("foreign-session").set({
      restaurantId, branchId: "branch-b", orderId: "foreign-order",
      captureSessionId: "foreign-session", createdBy: "other-device",
      deviceId: "other-device", employeeId: "other-waiter", state: "pending",
    });

    await assert.rejects(
      () => resolveStaleLocalOrderCaptureCore(
        db,
        {restaurantId, branchId, orderId: "foreign-order", captureSessionId: "foreign-session", reason: "Sucursal A intento resolver una captura de otra sucursal"},
        {auth: {uid: "admin-device"}, app: {appId: "emulator"}},
      ),
      /permission-denied|no pertenece a la sucursal/i,
    );
    assert.equal((await root.collection("orders").doc("foreign-order").get()).data()?.pendingCaptureCount, 1);
    assert.equal((await root.collection("orders").doc("foreign-order").collection("captureSessions").doc("foreign-session").get()).data()?.state, "pending");
  });

  it("same submission retry does not duplicate quantity or batch", async () => {
    await root.collection("products").doc("taco").update({price: 9});
    const request = requestFor("submission-retry", [line("line-retry", 2, 9)]);
    const first = await submitLocalOrderCaptureCore(db, request, context()) as Record<string, unknown>;
    let second: Record<string, unknown> = {};
    for (let retry = 0; retry < 10; retry++) {
      second = await submitLocalOrderCaptureCore(db, request, context()) as Record<string, unknown>;
      assert.deepEqual(second, first);
    }
    const items = await root.collection("orders").doc(orderId).collection("items").get();
    const batches = await root.collection("orders").doc(orderId).collection("kitchenBatches").get();
    assert.deepEqual(second, first);
    assert.equal(items.size, 1);
    assert.equal(items.docs[0].data().qty, 2);
    assert.equal(batches.size, 1);
    assert.equal((await root.collection("activityLog").doc("capture_submission_submission-retry").get()).data()?.sendToKitchen, true);
  });

  it("rejects an old submission marker from resolving a new capture generation", async () => {
    const oldRequest = requestFor("submission-old-generation", [line("line-old-generation", 1, 10)]);
    await submitLocalOrderCaptureCore(db, oldRequest, context());
    await beginAndMarkCapture("new-generation", context());

    await assert.rejects(
      () => submitLocalOrderCaptureCore(
        db,
        {...oldRequest, captureSessionId: "new-generation"},
        context(),
      ),
      /failed-precondition|otra generacion/i,
    );
    const order = (await root.collection("orders").doc(orderId).get()).data()!;
    const session = (await root.collection("orders").doc(orderId)
      .collection("captureSessions").doc("new-generation").get()).data()!;
    assert.equal(order.pendingCaptureCount, 1);
    assert.equal(session.state, "pending");
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 1);
  });

  it("recovers an already-committed legacy +32 submission only when begin bound it first", async () => {
    const oldRequest = requestFor("submission-legacy-recovery", [line("line-legacy-recovery", 2, 10)]);
    await submitLocalOrderCaptureCore(db, oldRequest, context());
    const captureSessionId = "legacy-recovery-session";
    await beginLocalOrderCaptureCore(db, {
      restaurantId,
      branchId,
      orderId,
      captureSessionId,
      legacySubmissionId: oldRequest.id,
      legacyPayloadHash: oldRequest.payloadHash,
    }, context());
    await markLocalOrderCaptureChangedCore(db, {
      restaurantId, branchId, orderId, captureSessionId,
    }, context());

    const result = await submitLocalOrderCaptureCore(
      db,
      {...oldRequest, captureSessionId},
      context(),
    ) as Record<string, unknown>;
    const [order, items, session] = await Promise.all([
      root.collection("orders").doc(orderId).get(),
      root.collection("orders").doc(orderId).collection("items").get(),
      root.collection("orders").doc(orderId).collection("captureSessions").doc(captureSessionId).get(),
    ]);
    assert.equal(result.captureSessionId, captureSessionId);
    assert.equal(order.data()?.pendingCaptureCount, 0);
    assert.equal(items.size, 1);
    assert.equal(items.docs[0].data().qty, 2);
    assert.equal(session.data()?.state, "resolved");
  });

  it("resolution recovers a committed result after a lost callable response", async () => {
    const request = requestFor("submission-lost-response", [line("line-lost", 2, 10)]);
    const submitted = await submitLocalOrderCaptureCore(db, request, context()) as Record<string, unknown>;
    const resolved = await resolveLocalOrderCaptureSubmissionCore(db, request, context()) as Record<string, unknown>;
    assert.equal(resolved.state, "committed");
    assert.deepEqual(resolved.result, submitted);
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 1);
    assert.equal((await root.collection("orders").doc(orderId).collection("kitchenBatches").get()).size, 1);
  });

  it("authoritative abort tombstone prevents a delayed submission from committing", async () => {
    const request = requestFor("submission-aborted", [line("line-aborted", 2, 10)]);
    const result = await resolveLocalOrderCaptureSubmissionCore(db, request, context()) as Record<string, unknown>;
    assert.equal(result.state, "aborted");
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, request, context()),
      /failed-precondition|cancelado de forma autoritativa/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
    assert.equal((await root.collection("orders").doc(orderId).collection("kitchenBatches").get()).size, 0);
  });

  it("submit and abort race on one marker and cannot produce a partial duplicate", async () => {
    const request = requestFor("submission-race-resolution", [line("line-race", 4, 10)]);
    const outcomes = await Promise.allSettled([
      submitLocalOrderCaptureCore(db, request, context()),
      resolveLocalOrderCaptureSubmissionCore(db, request, context()),
    ]);
    const marker = (await root.collection("activityLog").doc("capture_submission_submission-race-resolution").get()).data()!;
    const items = await root.collection("orders").doc(orderId).collection("items").get();
    const batches = await root.collection("orders").doc(orderId).collection("kitchenBatches").get();
    assert.equal(marker.state === "committed" || marker.state === "aborted", true);
    if (marker.state === "committed") {
      assert.equal(outcomes.some((outcome) => outcome.status === "fulfilled"), true);
      assert.equal(items.size, 1);
      assert.equal(items.docs[0].data().qty, 4);
      assert.equal(batches.size, 1);
    } else {
      assert.equal(items.size, 0);
      assert.equal(batches.size, 0);
    }
  });

  it("does not create an abort marker for an unregistered device", async () => {
    await root.collection("devices").doc(uid).delete();
    const request = requestFor("resolver-no-device", [line("line-no-device", 1, 10)]);
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /permission-denied|dispositivo/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-no-device").get()).exists, false);
  });

  it("does not create an abort marker for a device assigned to another branch", async () => {
    await root.collection("devices").doc(uid).update({branchId: "branch-b"});
    const request = requestFor("resolver-wrong-branch", [line("line-wrong-branch", 1, 10)]);
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /permission-denied|sucursal/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-wrong-branch").get()).exists, false);
  });

  it("does not create an abort marker for an inactive device or employee", async () => {
    const request = requestFor("resolver-inactive-device", [line("line-inactive-device", 1, 10)]);
    await root.collection("devices").doc(uid).update({active: false});
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /permission-denied|dispositivo/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-inactive-device").get()).exists, false);

    await root.collection("devices").doc(uid).update({active: true});
    await root.collection("employees").doc(employeeId).update({active: false});
    const employeeRequest = requestFor("resolver-inactive-employee", [line("line-inactive-employee", 1, 10)]);
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, employeeRequest, context()),
      /permission-denied|activo|permiso/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-inactive-employee").get()).exists, false);
  });

  it("does not create an abort marker when the employee lost order permission", async () => {
    await root.collection("employees").doc(employeeId).update({canTakeOrders: false});
    const request = requestFor("resolver-no-permission", [line("line-no-permission", 1, 10)]);
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /permission-denied|permiso/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-no-permission").get()).exists, false);
  });

  it("does not create an abort marker when the order scope differs", async () => {
    await root.collection("orders").doc(orderId).update({branchId: "branch-b"});
    const request = requestFor("resolver-wrong-order-branch", [line("line-wrong-order-branch", 1, 10)]);
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /failed-precondition|otra sucursal/i,
    );
    assert.equal((await root.collection("activityLog").doc("capture_submission_resolver-wrong-order-branch").get()).exists, false);
  });

  it("does not create an abort marker under another restaurant", async () => {
    const otherRestaurant = db.collection("restaurants").doc("other-restaurant");
    const request = {
      ...requestFor("resolver-cross-restaurant", [line("line-cross-restaurant", 1, 10)]),
      restaurantId: "other-restaurant",
    };
    await assert.rejects(
      () => resolveLocalOrderCaptureSubmissionCore(db, request, context()),
      /permission-denied|dispositivo/i,
    );
    assert.equal((await otherRestaurant.collection("activityLog").doc("capture_submission_resolver-cross-restaurant").get()).exists, false);
  });

  it("confirms products that do not require kitchen without creating a kitchen batch", async () => {
    await root.collection("products").doc("soda").set({
      name: "Agua", categoryName: "Bebidas", active: true, sendToKitchen: false,
      affectsKitchenStock: false, price: 8,
    });
    const sodaLine = {
      ...line("line-soda", 2, 8), productId: "soda", productName: "Agua",
      categoryName: "Bebidas", sendToKitchen: false,
    };
    const result = await submitLocalOrderCaptureCore(
      db,
      requestFor("submission-soda", [sodaLine], false),
      context(),
    ) as Record<string, unknown>;
    const item = (await root.collection("orders").doc(orderId).collection("items").doc("line-soda").get()).data()!;
    const batches = await root.collection("orders").doc(orderId).collection("kitchenBatches").get();
    assert.equal(result.acceptedQty, 2);
    assert.equal(result.sentCount, 0);
    assert.equal(result.collectionQueries, 3);
    assert.equal(item.kitchenStatus, "not_required");
    assert.equal(item.sendToKitchen, false);
    assert.equal(batches.size, 0);
    assert.equal((await root.collection("orders").doc(orderId).get()).data()?.total, 16);
  });

  it("preserves a prior partial payment while atomically recalculating the balance", async () => {
    await root.collection("orders").doc(orderId).update({total: 10, grossSubtotal: 10, netTotal: 10, pendingTotal: 10});
    await root.collection("orders").doc(orderId).collection("items").doc("old-item").set({
      qty: 1, unitPrice: 10, total: 10, status: "active", kitchenStatus: "sent", cancelStatus: "none",
    });
    await root.collection("orders").doc(orderId).collection("payments").doc("payment-a").set({
      status: "active", method: "cash", baseAmount: 5, appliedAmount: 5, totalAfterDiscount: 5,
    });
    const result = await submitLocalOrderCaptureCore(db, requestFor("submission-partial", [line("line-partial", 1, 10)]), context()) as Record<string, unknown>;
    const order = (await root.collection("orders").doc(orderId).get()).data()!;
    assert.equal(result.acceptedQty, 1);
    assert.equal(order.total, 20);
    assert.equal(order.paidTotal, 5);
    assert.equal(order.pendingTotal, 15);
    assert.equal(order.paymentStatus, "partial");
  });

  it("serializes two meseros submitting to the same order without overwriting either", async () => {
    const first = requestFor("submission-concurrent-a", [line("line-concurrent-a", 2, 10)]);
    const second = requestFor("submission-concurrent-b", [line("line-concurrent-b", 3, 10)]);
    await Promise.all([
      submitLocalOrderCaptureCore(db, first, context()),
      submitLocalOrderCaptureCore(db, second, context()),
    ]);
    const orderRef = root.collection("orders").doc(orderId);
    const [order, items, batches, sequence] = await Promise.all([
      orderRef.get(), orderRef.collection("items").get(), orderRef.collection("kitchenBatches").get(),
      root.collection("branches").doc(branchId).collection("kitchenDailySequences").doc("2026-11-23").get(),
    ]);
    assert.equal(items.size, 2);
    assert.equal(items.docs.reduce((sum, doc) => sum + Number(doc.data().qty), 0), 5);
    assert.equal(order.data()?.total, 50);
    assert.equal(batches.size, 2);
    assert.equal(sequence.data()?.lastSequence, 2);
    assert.equal(batches.docs.some((doc) => doc.data().type === "express"), true);
  });

  it("rejects reusing submission id with different payload", async () => {
    await submitLocalOrderCaptureCore(db, requestFor("submission-reuse", [line("line-a", 1, 10)]), context());
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("submission-reuse", [line("line-b", 2, 10)]), context()),
      /already-exists|otro contenido/i,
    );
  });

  it("rejects terminal orders without writing", async () => {
    await root.collection("orders").doc(orderId).update({status: "paid", paymentStatus: "paid", pendingTotal: 0});
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("submission-terminal", [line("line-terminal", 1, 10)]), context()),
      /failed-precondition|pagada o cancelada/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
    assert.equal((await root.collection("activityLog").doc("capture_submission_submission-terminal").get()).exists, false);
  });

  it("rejects a changed price and preserves the draft", async () => {
    await root.collection("products").doc("taco").update({price: 15});
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("submission-price", [line("line-price", 1, 10)]), context()),
      /failed-precondition|precio.*cambio/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
  });

  it("rejects a UTF-8 payload over the safe request size before any write", async () => {
    const oversized = {...line("line-large", 1, 10), notes: "ñ".repeat(350_001)};
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("submission-large", [oversized]), context()),
      /resource-exhausted|tamano permitido/i,
    );
    assert.equal((await root.collection("orders").doc(orderId).collection("items").get()).size, 0);
    assert.equal((await root.collection("activityLog").doc("capture_submission_submission-large").get()).exists, false);
  });

  it("rejects device branch mismatch", async () => {
    await root.collection("devices").doc(uid).update({branchId: "branch-b"});
    await assert.rejects(
      () => submitLocalOrderCaptureCore(db, requestFor("submission-branch", [line("line-branch", 1, 10)]), context()),
      /permission-denied|sucursal/i,
    );
  });
});

async function seedBase() {
  await root.collection("devices").doc(uid).set({active: true, restaurantId, branchId, branchName: "Sucursal A", employeeId});
  await root.collection("employees").doc(employeeId).set({name: "Mesero", active: true, canTakeOrders: true});
  await root.collection("products").doc("taco").set({name: "Taco", categoryName: "Tacos", active: true, sendToKitchen: true, affectsKitchenStock: false, price: 10});
  await root.collection("branches").doc(branchId).set({name: "Sucursal A"});
  await root.collection("tables").doc("table-a").set({name: "Mesa 1", status: "occupied", currentOrderId: orderId, branchId});
  await root.collection("orders").doc(orderId).set({
    restaurantId, restaurantName: "Restaurante", branchId, branchName: "Sucursal A",
    tableId: "table-a", tableName: "Mesa 1", tableIds: ["table-a"], orderType: "dine_in",
    status: "open", kitchenStatus: "pending", paymentStatus: "pending", total: 0,
    grossSubtotal: 0, netTotal: 0, paidTotal: 0, pendingTotal: 0, captureRevision: 0,
    businessDate: "2026-11-23",
  });
}

async function beginAndMarkCapture(captureSessionId: string, authContext: ReturnType<typeof context>) {
  const data = {restaurantId, branchId, orderId, captureSessionId};
  await beginLocalOrderCaptureCore(db, data, authContext);
  await markLocalOrderCaptureChangedCore(db, data, authContext);
}

function line(id: string, qty: number, unitPrice: number) {
  return {
    schemaVersion: 1, id, restaurantId, restaurantName: "Restaurante", branchId,
    branchName: "Sucursal A", orderId, tableId: "table-a", tableName: "Mesa 1",
    tableIds: ["table-a"], tableNames: ["Mesa 1"], tableGroupLabel: "",
    deviceUid: uid, employeeId, employeeName: "Mesero", personNumber: 1,
    personName: "Persona 1", productId: "taco", productName: "Taco",
    categoryId: "tacos", categoryName: "Tacos", qty, unitPrice, notes: "",
    sendToKitchen: true, affectsKitchenStock: false, kitchenStockItemId: null,
    kitchenStockItemName: null, kitchenStockUnit: null, stockConsumptionQty: null,
    recipeItems: [], appliedPlatformId: null, appliedPlatformName: null,
    priceSource: "store", capturedAtMicros: 1_795_411_200_000_000,
  };
}

function requestFor(id: string, lines: Array<Record<string, unknown>>, sendToKitchen = true) {
  const payloadJson = JSON.stringify(lines);
  return {id, restaurantId, branchId, orderId, sendToKitchen, payloadJson,
    payloadHash: createHash("sha256").update(payloadJson).digest("hex")};
}

function context() { return {auth: {uid}, app: {appId: "emulator"}}; }
