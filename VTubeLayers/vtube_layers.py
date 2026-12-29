#!/usr/bin/env python3
"""VTube Layers - 2D avatar editor for Linux."""
import sys, json, math, time, uuid, unicodedata
from pathlib import Path

from PySide6.QtCore import Qt, QTimer, QPointF, QItemSelectionModel, QThread, Signal
from PySide6.QtGui import QAction, QPixmap, QPainter, QMovie, QColor, QPen, QBrush, QImage, QTransform
from PySide6.QtWidgets import (
    QApplication, QMainWindow, QWidget, QGraphicsView, QGraphicsScene,
    QGraphicsItem, QGraphicsPixmapItem, QGraphicsEllipseItem, QGraphicsLineItem, QVBoxLayout, QHBoxLayout,
    QPushButton, QListWidget, QListWidgetItem, QFileDialog, QLabel,
    QDoubleSpinBox, QDockWidget, QFormLayout, QGroupBox, QMessageBox,
    QSplitter, QComboBox, QInputDialog, QAbstractItemView, QCheckBox, QScrollArea,
    QGraphicsColorizeEffect
)

try:
    import sounddevice as sd
    import numpy as np
    AUDIO_AVAILABLE = True
except Exception:
    sd = None
    np = None
    AUDIO_AVAILABLE = False

try:
    import cv2
    import mediapipe as mp
    TRACKING_AVAILABLE = True
except Exception:
    cv2 = None
    mp = None
    TRACKING_AVAILABLE = False

# Line-boil rendering is independent from webcam tracking. Keep its imports
# separate so the effect can still be used when MediaPipe is unavailable.
try:
    import cv2 as boil_cv2
    import numpy as boil_np
    BOIL_AVAILABLE = True
except Exception:
    boil_cv2 = None
    boil_np = None
    BOIL_AVAILABLE = False

ROLES = ["Nenhum", "Cabeça", "Olho esquerdo", "Olho direito", "Ambos os olhos",
         "Boca", "Sobrancelha esquerda", "Sobrancelha direita", "Ambas as sobrancelhas", "Cabelo", "Corpo"]


class PivotHandle(QGraphicsEllipseItem):
    def __init__(self, layer):
        super().__init__(-6, -6, 12, 12, layer.item)
        self.layer = layer
        self.setBrush(QBrush(QColor("#ffcc55")))
        self.setPen(QPen(QColor("#17191f"), 1.5))
        self.setZValue(10000)
        self.setFlags(QGraphicsEllipseItem.ItemIsMovable | QGraphicsEllipseItem.ItemSendsGeometryChanges)
        self.setCursor(Qt.CrossCursor)
        self.setToolTip("Arraste para mover o pivô")

    def mouseReleaseEvent(self, event):
        super().mouseReleaseEvent(event)
        self.layer.pivot = QPointF(self.pos())
        self.layer.item.setTransformOriginPoint(self.layer.pivot)
        self.layer.main.sync_pivot_controls(self.layer)


class BoneHandle(QGraphicsEllipseItem):
    """Draggable endpoint of a per-layer rig bone."""
    def __init__(self, layer, endpoint):
        super().__init__(-7, -7, 14, 14, layer.item)
        self.layer = layer
        self.endpoint = endpoint
        color = "#ffd166" if endpoint == "root" else "#66e3ff"
        self.setBrush(QBrush(QColor(color)))
        self.setPen(QPen(QColor("#14212b"), 1.5))
        self.setZValue(12002 if endpoint == "root" else 12003)
        self.setFlags(QGraphicsItem.ItemIsMovable | QGraphicsItem.ItemSendsGeometryChanges)
        self.setCursor(Qt.CrossCursor)
        self.setToolTip("Articulação: arraste para definir onde a parte se prende." if endpoint == "root"
                        else "Direção: arraste para indicar para que lado esta parte deve se mover.")

    def itemChange(self, change, value):
        result = super().itemChange(change, value)
        if change == QGraphicsItem.ItemPositionHasChanged:
            self.layer.update_bone_line()
        return result

    def mouseReleaseEvent(self, event):
        super().mouseReleaseEvent(event)
        self.layer.main.on_bone_handle_moved(self.layer, self.endpoint, self.pos())


class LayerPixmapItem(QGraphicsPixmapItem):
    def __init__(self, pixmap, main):
        super().__init__(pixmap)
        self.main = main

    def mouseReleaseEvent(self, event):
        super().mouseReleaseEvent(event)
        self.main.sync_scene_selection_transforms()


class AvatarLayer:
    def __init__(self, path, item, main, data=None):
        data = data or {}
        self.path = str(path)
        self.uid = str(data.get("layer_id") or uuid.uuid4())
        self.parent_uid = data.get("parent_layer_id")
        self.name = data.get("name", Path(path).name)
        self.item = item
        self.main = main
        self.movie = None
        self.role = data.get("role", "Nenhum")
        self.head_perspective_migrated = bool(data.get("head_perspective_migrated", False))
        # How strongly the 2D head layer narrows and shears when turning.
        self.head_perspective_amount = float(data.get("head_perspective_amount", 160.0))
        self.sensitivity = float(data.get("sensitivity", 1.0))
        self.opacity = float(data.get("opacity", 1.0))
        self.visible = bool(data.get("visible", True))
        self.pivot = QPointF(float(data.get("pivot_x", 0)), float(data.get("pivot_y", 0)))
        self.move_x = float(data.get("move_x", 35))
        self.move_y = float(data.get("move_y", 25))
        self.open_amount = float(data.get("open_amount", 1.0))
        self.close_amount = float(data.get("close_amount", 0.0))
        self.track_signal = data.get("track_signal", "Automático pela parte")
        self.track_axis = data.get("track_axis", "Posição Y")
        self.signal_min = float(data.get("signal_min", -1.0))
        self.signal_max = float(data.get("signal_max", 1.0))
        self.output_min = float(data.get("output_min", -25.0))
        self.output_max = float(data.get("output_max", 25.0))
        self.min_x = float(data.get("min_x", -35))
        self.max_x = float(data.get("max_x", 35))
        self.min_y = float(data.get("min_y", -20))
        self.max_y = float(data.get("max_y", 20))
        self.base_pos = QPointF(float(data.get("x", 0)), float(data.get("y", 0)))
        self.base_rotation = float(data.get("rotation", 0))
        self.base_scale = float(data.get("scale", 1))
        self.voice_mode = data.get("voice_mode", "Normal")
        self.voice_smoothing = float(data.get("voice_smoothing", 0.12))
        self.voice_alpha = 1.0
        self.voice_target_alpha = 1.0
        self.animation = data.get("animation", "Nenhuma")
        self.animation_amount = float(data.get("animation_amount", 20))
        # Per-layer hand-drawn line-boil animation. Frame zero is always the
        # original image; the configured variants are shown between repeats.
        self.boil_mode = data.get("boil_mode", "Desligado")
        self.boil_frame_count = int(data.get("boil_frame_count", 1))
        self.boil_intensity = float(data.get("boil_intensity", 0.8))
        self.boil_fps = float(data.get("boil_fps", 6.0))
        self.original_pixmap = QPixmap(item.pixmap())
        # A duplicated layer can keep a deterministic, non-animated contour
        # variation. Its seed and intensity are saved in the .vtl project.
        self.copy_edge_variation = bool(data.get("copy_edge_variation", False))
        self.copy_edge_intensity = float(data.get("copy_edge_intensity", 0.9))
        self.copy_edge_seed = int(data.get("copy_edge_seed", 0))
        self.boil_frames = []
        self.boil_variant_items = []
        self.boil_blank_pixmap = QPixmap()
        self.boil_last_frame = -1
        self.is_gif = str(path).lower().endswith(".gif")
        self.filtered_tracking_pair = None
        self.filtered_tracking_pair_name = None
        self.filtered_tracking_pair_time = 0.0
        self.stretch_mode = data.get("stretch_mode", "Nenhum")
        self.stretch_amount = float(data.get("stretch_amount", 30.0))
        # When enabled, facial tracking drives only the squash/stretch deformation.
        # The layer keeps its local position/rotation/uniform scale while it deforms.
        self.squash_lock_position = bool(data.get("squash_lock_position", True))
        # Per-layer input stabilization suppresses tiny webcam landmark fluctuations.
        self.tracking_stability = float(data.get("tracking_stability", 70.0))
        self.filtered_tracking_signal = None
        self.filtered_tracking_signal_name = None
        self.filtered_tracking_signal_time = 0.0
        # Per-layer response smoothing (seconds): separate attack and return.
        self.motion_smoothing = float(data.get("motion_smoothing", 0.12))
        self.return_smoothing = float(data.get("return_smoothing", 0.22))
        # Per-layer spring physics. The hair/cloth image itself is never tracked;
        # physics is driven by estimated head/upper-body motion from face landmarks.
        self.physics_mode = data.get("physics_mode", "Desligada")
        self.physics_action = data.get("physics_action", "Automático")
        self.physics_intensity = float(data.get("physics_intensity", 100.0))
        self.physics_stiffness = float(data.get("physics_stiffness", 18.0))
        self.physics_damping = float(data.get("physics_damping", 6.0))
        self.physics_max_angle = float(data.get("physics_max_angle", 28.0))
        self.physics_max_offset = float(data.get("physics_max_offset", 16.0))
        self.physics_rotation = 0.0
        self.physics_angular_velocity = 0.0
        self.physics_offset_x = 0.0
        self.physics_offset_y = 0.0
        self.physics_velocity_x = 0.0
        self.physics_velocity_y = 0.0
        self.track_scale_x = 1.0
        self.track_scale_y = 1.0
        self.track_shear_x = 0.0
        self.track_shear_y = 0.0
        self.target_track_shear_x = 0.0
        self.target_track_shear_y = 0.0
        self.track_dx = 0.0
        self.track_dy = 0.0
        self.track_rotation = 0.0
        self.track_scale = 1.0
        self.target_track_scale_x = 1.0
        self.target_track_scale_y = 1.0
        self.target_track_dx = 0.0
        self.target_track_dy = 0.0
        self.target_track_rotation = 0.0
        self.target_track_scale = 1.0
        self.animation_y = 0.0
        self.brightness_effect = QGraphicsColorizeEffect()
        self.brightness_effect.setColor(QColor("white"))
        self.brightness_effect.setStrength(0.0)
        self.item.setGraphicsEffect(self.brightness_effect)
        self.item.setPos(self.base_pos)
        self.item.setScale(self.base_scale)
        self.item.setRotation(self.base_rotation)
        self.item.setOpacity(self.opacity)
        self.item.setVisible(self.visible)
        self.item.setTransformOriginPoint(self.pivot)
        self.pivot_handle = PivotHandle(self)
        self.pivot_handle.setPos(self.pivot)

        self.bone_enabled = bool(data.get("bone_enabled", False))
        self.bone_root = QPointF(
            float(data.get("bone_root_x", self.pivot.x())),
            float(data.get("bone_root_y", self.pivot.y()))
        )
        self.bone_tip = QPointF(
            float(data.get("bone_tip_x", self.pivot.x())),
            float(data.get("bone_tip_y", self.pivot.y() - 40.0))
        )
        self.bone_line = QGraphicsLineItem(0.0, 0.0, 0.0, 0.0, self.item)
        self.bone_line.setPen(QPen(QColor("#66e3ff"), 3, Qt.SolidLine, Qt.RoundCap))
        self.bone_line.setZValue(12001)
        self.bone_line.setAcceptedMouseButtons(Qt.NoButton)
        self.bone_root_handle = BoneHandle(self, "root")
        self.bone_tip_handle = BoneHandle(self, "tip")
        self.bone_root_handle.setPos(self.bone_root)
        self.bone_tip_handle.setPos(self.bone_tip)
        self.update_bone_line()
        self.set_bone_visible(False)

    def update_bone_line(self):
        if not hasattr(self, "bone_line"):
            return
        root = self.bone_root_handle.pos()
        tip = self.bone_tip_handle.pos()
        self.bone_line.setLine(root.x(), root.y(), tip.x(), tip.y())

    def set_bone_visible(self, visible):
        visible = bool(visible and self.bone_enabled)
        self.bone_line.setVisible(visible)
        self.bone_root_handle.setVisible(visible)
        self.bone_tip_handle.setVisible(visible)


class LayerList(QListWidget):
    def __init__(self, main):
        super().__init__()
        self.main = main
        self.setDragDropMode(QAbstractItemView.InternalMove)
        self.setDefaultDropAction(Qt.MoveAction)
        self.model().rowsMoved.connect(self.main.reorder_from_list)


class AvatarView(QGraphicsView):
    def __init__(self, scene, main):
        super().__init__(scene)
        self.main = main
        self._cycle_click_pos = None
        self._cycle_layer_uids = []
        self._cycle_index = -1
        self.setRenderHints(QPainter.Antialiasing | QPainter.SmoothPixmapTransform)
        self.setDragMode(QGraphicsView.RubberBandDrag)
        self.setBackgroundBrush(QColor("#20232b"))
        self.setViewportUpdateMode(QGraphicsView.FullViewportUpdate)
        self.setTransformationAnchor(QGraphicsView.AnchorUnderMouse)
        self.setResizeAnchor(QGraphicsView.AnchorViewCenter)
        self.setMinimumSize(520, 420)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setToolTip(
            "Clique numa parte visível para selecionar a camada; Ctrl + clique adiciona/remove "
            "camadas da seleção. Alt + clique alterna entre camadas sobrepostas."
        )

    def layers_at(self, scene_pos):
        """Return visible avatar layers under a point, topmost first."""
        found = []
        for hit in self.scene().items(
            scene_pos, Qt.IntersectsItemShape, Qt.DescendingOrder
        ):
            # Let the rig/pivot handles receive their own drag events.
            if isinstance(hit, (BoneHandle, PivotHandle)):
                continue
            current = hit
            layer_match = None
            while current is not None:
                for layer in self.main.layers:
                    if current is layer.item:
                        layer_match = layer
                        break
                if layer_match is not None:
                    break
                current = current.parentItem()
            if layer_match is not None and layer_match.visible and layer_match not in found:
                found.append(layer_match)
        return found

    def mousePressEvent(self, event):
        picked_layer = None
        if event.button() == Qt.LeftButton and not (
            event.modifiers() & Qt.ShiftModifier
        ):
            scene_pos = self.mapToScene(event.pos())
            hits = self.layers_at(scene_pos)
            if hits:
                if event.modifiers() & Qt.AltModifier:
                    # Alt-click cycles through overlapping layers at the same pixel.
                    uids = [layer.uid for layer in hits]
                    pos = (event.pos().x(), event.pos().y())
                    same_spot = (
                        self._cycle_click_pos is not None
                        and abs(pos[0] - self._cycle_click_pos[0]) <= 6
                        and abs(pos[1] - self._cycle_click_pos[1]) <= 6
                        and uids == self._cycle_layer_uids
                    )
                    self._cycle_index = (
                        (self._cycle_index + 1) % len(hits) if same_spot else 0
                    )
                    self._cycle_click_pos = pos
                    self._cycle_layer_uids = uids
                    picked_layer = hits[self._cycle_index]
                else:
                    self._cycle_click_pos = None
                    self._cycle_layer_uids = []
                    self._cycle_index = -1
                    picked_layer = hits[0]
        else:
            self._cycle_click_pos = None
            self._cycle_layer_uids = []
            self._cycle_index = -1

        super().mousePressEvent(event)
        if picked_layer is not None:
            additive = bool(event.modifiers() & Qt.ControlModifier)
            self.main.select_layer_from_canvas(picked_layer, additive=additive)

    def wheelEvent(self, event):
        factor = 1.15 if event.angleDelta().y() > 0 else 1 / 1.15
        self.scale(factor, factor)

    def keyPressEvent(self, event):
        # QListWidget's ExtendedSelection already provides Shift-click ranges
        # and Ctrl-click toggling. These shortcuts make the same workflow
        # available without relying on the default platform bindings.
        if event.key() == Qt.Key_A and event.modifiers() & Qt.ControlModifier:
            self.selectAll()
            event.accept()
            return
        if event.key() == Qt.Key_Escape:
            self.clearSelection()
            self.setCurrentRow(-1)
            event.accept()
            return
        if event.key() in (Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down):
            step = 10 if event.modifiers() & Qt.ShiftModifier else 1
            dx = (-step if event.key() == Qt.Key_Left else step if event.key() == Qt.Key_Right else 0)
            dy = (-step if event.key() == Qt.Key_Up else step if event.key() == Qt.Key_Down else 0)
            self.main.nudge_selected(dx, dy)
            event.accept()
            return
        super().keyPressEvent(event)


class FaceTrackingWorker(QThread):
    """Runs webcam capture and MediaPipe away from the Qt interface thread."""
    frame_ready = Signal(object, object, str, str)
    failed = Signal(str)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.recalibrate_requested = False
        self.calibration_frames = 45

    @staticmethod
    def distance(a, b):
        return math.hypot(a.x-b.x, a.y-b.y)

    @staticmethod
    def clamp(value, low, high):
        return max(low, min(high, value))

    def run(self):
        cap = None
        mesh = None
        try:
            cap = cv2.VideoCapture(0)
            if not cap.isOpened():
                self.failed.emit("Não foi possível abrir a webcam.")
                return

            # Avoid large camera frames and stale buffered frames.
            cap.set(cv2.CAP_PROP_FRAME_WIDTH, 640)
            cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 480)
            cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
            mesh = mp.solutions.face_mesh.FaceMesh(
                max_num_faces=1, refine_landmarks=True,
                min_detection_confidence=0.5, min_tracking_confidence=0.5
            )

            neutral_head_yaw = None
            yaw_samples = []
            head_is_side = False

            while not self.isInterruptionRequested():
                ok, frame = cap.read()
                if not ok:
                    time.sleep(0.01)
                    continue

                frame = cv2.flip(frame, 1)
                height, width = frame.shape[:2]
                if width > 640:
                    scale = 640.0 / width
                    frame = cv2.resize(
                        frame, (640, max(1, int(height * scale))),
                        interpolation=cv2.INTER_AREA
                    )

                rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
                result = mesh.process(rgb)
                tracking = None
                status_text = "Procurando rosto..."
                pose_text = "Cabeça: aguardando rosto..."

                if result.multi_face_landmarks:
                    lm = result.multi_face_landmarks[0].landmark
                    cx = (lm[33].x + lm[263].x) / 2.0
                    cy = (lm[33].y + lm[263].y) / 2.0
                    roll = math.degrees(math.atan2(
                        lm[263].y-lm[33].y, lm[263].x-lm[33].x
                    ))

                    eye_dx = lm[263].x - lm[33].x
                    eye_dy = lm[263].y - lm[33].y
                    eye_span = math.hypot(eye_dx, eye_dy) + 1e-6
                    eye_mid_x = (lm[33].x + lm[263].x) * 0.5
                    eye_mid_y = (lm[33].y + lm[263].y) * 0.5
                    nose_offset = (
                        (lm[1].x - eye_mid_x) * (eye_dx / eye_span)
                        + (lm[1].y - eye_mid_y) * (eye_dy / eye_span)
                    ) / eye_span

                    if self.recalibrate_requested:
                        neutral_head_yaw = None
                        yaw_samples = []
                        head_is_side = False
                        self.recalibrate_requested = False

                    if neutral_head_yaw is None:
                        yaw_samples.append(nose_offset)
                        if len(yaw_samples) >= self.calibration_frames:
                            ordered = sorted(yaw_samples)
                            neutral_head_yaw = ordered[len(ordered) // 2]
                        head_yaw = 0.0
                        pose_text = (
                            "Cabeça: calibrando de frente... "
                            f"{min(self.calibration_frames, len(yaw_samples))}/"
                            f"{self.calibration_frames}"
                        )
                    else:
                        yaw_delta = nose_offset - neutral_head_yaw
                        dead_zone = 0.020
                        yaw_magnitude = max(0.0, abs(yaw_delta) - dead_zone)
                        yaw_response = self.clamp(yaw_magnitude / 0.13, 0.0, 1.0)
                        head_yaw = (
                            math.copysign(yaw_response, yaw_delta)
                            if yaw_response > 0.0 else 0.0
                        )

                        if not head_is_side and abs(yaw_delta) >= 0.060:
                            head_is_side = True
                        elif head_is_side and abs(yaw_delta) <= 0.038:
                            head_is_side = False
                        pose_text = (
                            "Cabeça: De lado" if head_is_side else "Cabeça: De frente"
                        )

                    left_ear = (
                        self.distance(lm[160], lm[144]) + self.distance(lm[158], lm[153])
                    ) / (2*self.distance(lm[33], lm[133]) + 1e-6)
                    right_ear = (
                        self.distance(lm[385], lm[380]) + self.distance(lm[387], lm[373])
                    ) / (2*self.distance(lm[362], lm[263]) + 1e-6)
                    eye_open = self.clamp(((left_ear + right_ear) / 2.0 - 0.10) / 0.19, 0.0, 1.0)
                    mouth_ratio = self.distance(lm[13], lm[14]) / (
                        self.distance(lm[78], lm[308]) + 1e-6
                    )
                    mouth_open = self.clamp((mouth_ratio - 0.015) / 0.22, 0.0, 1.0)
                    brow_left = self.distance(lm[105], lm[159])
                    brow_right = self.distance(lm[334], lm[386])
                    brow_raise = self.clamp(
                        ((brow_left + brow_right) / 2.0 - 0.025) / 0.075, 0.0, 1.0
                    )

                    def iris_xy(indices, horizontal_corners, vertical_points):
                        ix = sum(lm[i].x for i in indices) / len(indices)
                        iy = sum(lm[i].y for i in indices) / len(indices)
                        xa = lm[horizontal_corners[0]].x
                        xb = lm[horizontal_corners[1]].x
                        yt = lm[vertical_points[0]].y
                        yb = lm[vertical_points[1]].y
                        gx = self.clamp(
                            ((ix-min(xa, xb)) / (abs(xb-xa)+1e-6) - 0.5) * 2.0,
                            -1.0, 1.0
                        )
                        gy = self.clamp(
                            ((iy-min(yt, yb)) / (abs(yb-yt)+1e-6) - 0.5) * 2.0,
                            -1.0, 1.0
                        )
                        return gx, gy

                    gaze_left, gaze_left_y = (
                        iris_xy([468,469,470,471,472], (33,133), (159,145))
                        if len(lm) > 472 else (0.0, 0.0)
                    )
                    gaze_right, gaze_right_y = (
                        iris_xy([473,474,475,476,477], (362,263), (386,374))
                        if len(lm) > 477 else (0.0, 0.0)
                    )
                    left_open = self.clamp((left_ear - 0.10) / 0.19, 0.0, 1.0)
                    right_open = self.clamp((right_ear - 0.10) / 0.19, 0.0, 1.0)

                    tracking = (
                        cx, cy, roll, eye_open, mouth_open, brow_raise,
                        gaze_left, gaze_right, left_open, right_open,
                        gaze_left_y, gaze_right_y, head_yaw
                    )
                    status_text = (
                        f"Rosto detectado | olhos {eye_open:.0%} | "
                        f"boca {mouth_open:.0%} | sobrancelhas {brow_raise:.0%}"
                    )

                preview_rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
                h, w, channels = preview_rgb.shape
                preview = QImage(
                    preview_rgb.data, w, h, channels*w, QImage.Format_RGB888
                ).copy()
                self.frame_ready.emit(preview, tracking, status_text, pose_text)
                # Cap the worker at ~30 FPS so MediaPipe cannot flood the GUI queue.
                time.sleep(0.025)

        except Exception as exc:
            self.failed.emit(f"Erro no rastreamento: {exc}")
        finally:
            if mesh is not None:
                try:
                    mesh.close()
                except Exception:
                    pass
            if cap is not None:
                cap.release()


class CameraPanel(QWidget):
    def __init__(self, main):
        super().__init__()
        self.main = main
        self.worker = None
        self.worker_failed = False
        layout = QVBoxLayout(self)
        self.status = QLabel("Rastreamento desligado")
        self.status.setWordWrap(True)
        self.preview = QLabel("Webcam")
        self.preview.setAlignment(Qt.AlignCenter)
        self.preview.setMinimumHeight(130)
        self.preview.setStyleSheet("background:#17191f;border:1px solid #444;border-radius:6px")
        self.head_pose_label = QLabel("Cabeça: aguardando rosto")
        self.head_pose_label.setStyleSheet("color:#d8dee9;font-weight:600;padding:3px")
        self.start = QPushButton("Iniciar rastreamento")
        self.start.clicked.connect(self.toggle)
        self.recalibrate = QPushButton("Recalibrar olhando de frente")
        self.recalibrate.clicked.connect(self.recalibrate_head_pose)
        layout.addWidget(self.preview); layout.addWidget(self.status)
        layout.addWidget(self.head_pose_label)
        layout.addWidget(self.start); layout.addWidget(self.recalibrate)
        if not TRACKING_AVAILABLE:
            self.status.setText("Rastreamento indisponível. Instale as dependências do requirements.txt.")

    def is_running(self):
        return self.worker is not None and self.worker.isRunning()

    def toggle(self):
        if self.is_running():
            worker = self.worker
            worker.requestInterruption()
            self.status.setText("Encerrando rastreamento...")
            if not worker.wait(2500):
                self.status.setText("Aguardando a webcam encerrar...")
                return
            self.worker = None
            self.start.setText("Iniciar rastreamento")
            self.status.setText("Rastreamento desligado")
            self.head_pose_label.setText("Cabeça: —")
            self.main.reset_tracking_pose()
            return

        if not TRACKING_AVAILABLE:
            QMessageBox.warning(
                self, "Dependências ausentes",
                "Execute ./run.sh para instalar OpenCV e MediaPipe."
            )
            return

        self.worker_failed = False
        worker = FaceTrackingWorker(self)
        worker.frame_ready.connect(self.on_frame_ready)
        worker.failed.connect(self.on_worker_failed)
        worker.finished.connect(self.on_worker_finished)
        self.worker = worker
        self.head_pose_label.setText("Cabeça: calibrando...")
        self.status.setText("Iniciando webcam...")
        self.start.setText("Parar rastreamento")
        worker.start()

    def on_frame_ready(self, preview, tracking, status_text, pose_text):
        self.status.setText(status_text)
        self.head_pose_label.setText(pose_text)
        self.preview.setPixmap(QPixmap.fromImage(preview).scaled(
            self.preview.size(), Qt.KeepAspectRatio, Qt.SmoothTransformation
        ))
        if tracking is not None:
            self.main.apply_tracking(*tracking)

    def on_worker_failed(self, message):
        self.worker_failed = True
        self.status.setText(message)
        self.head_pose_label.setText("Cabeça: erro no rastreamento")

    def on_worker_finished(self):
        worker = self.sender()
        if self.worker is worker:
            self.worker = None
        if worker is not None:
            worker.deleteLater()
        self.start.setText("Iniciar rastreamento")
        if not self.worker_failed:
            self.status.setText("Rastreamento desligado")
            self.head_pose_label.setText("Cabeça: —")
        self.main.reset_tracking_pose()

    def recalibrate_head_pose(self):
        if not self.is_running():
            self.head_pose_label.setText("Cabeça: inicie o rastreamento primeiro")
            return
        self.worker.recalibrate_requested = True
        self.head_pose_label.setText("Cabeça: mantenha reta para calibrar... 0/45")
        self.status.setText("Calibrando posição de frente. Olhe diretamente para a webcam.")

    def closeEvent(self, event):
        if self.is_running():
            worker = self.worker
            worker.requestInterruption()
            worker.wait(2500)
        super().closeEvent(event)


class VoicePanel(QWidget):
    """Microphone voice activity detector. Audio is analyzed locally and not recorded."""
    def __init__(self, main):
        super().__init__()
        self.main = main
        self.stream = None
        self.latest_level = 0.0
        self.noise_floor = 0.002
        self.voice_active = False
        self.last_voice_time = 0.0
        self.loud_frames = 0
        self.prev_x = 0.0
        self.prev_y = 0.0
        self.calibrate_until = 0.0
        self.filter_mode = "Corte grave + gate adaptativo"
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.poll_voice)
        layout = QVBoxLayout(self)
        self.device = QComboBox()
        self.device.addItem("Padrão do sistema", None)
        if AUDIO_AVAILABLE:
            try:
                for idx, info in enumerate(sd.query_devices()):
                    if info.get("max_input_channels", 0) > 0:
                        self.device.addItem(f"{idx}: {info['name']}", idx)
            except Exception:
                pass
        self.sensitivity = QDoubleSpinBox(); self.sensitivity.setRange(1, 100); self.sensitivity.setValue(70)
        self.sensitivity.setDecimals(0); self.sensitivity.setSuffix(" %")
        self.hold = QDoubleSpinBox(); self.hold.setRange(0, 3); self.hold.setValue(0.7)
        self.hold.setDecimals(2); self.hold.setSingleStep(0.1); self.hold.setSuffix(" s")
        self.noise_filter = QComboBox(); self.noise_filter.addItems([
            "Desligado", "Corte grave (80 Hz)", "Corte grave + gate adaptativo"])
        self.noise_filter.setCurrentText(self.filter_mode)
        self.noise_filter.currentTextChanged.connect(self.set_filter_mode)
        self.sensitivity.valueChanged.connect(self.reset_noise_floor)
        self.start_button = QPushButton("Iniciar microfone")
        self.start_button.clicked.connect(self.toggle)
        self.status = QLabel("Detecção de fala desligada")
        self.level_label = QLabel("Nível: 0%")
        self.level_label.setWordWrap(True)
        self.status.setWordWrap(True)
        form = QFormLayout()
        form.addRow("Microfone", self.device)
        form.addRow("Sensibilidade da fala", self.sensitivity)
        form.addRow("Manter camada após falar", self.hold)
        form.addRow("Filtro de ruído", self.noise_filter)
        layout.addLayout(form)
        layout.addWidget(self.start_button)
        layout.addWidget(self.status)
        layout.addWidget(self.level_label)
        if not AUDIO_AVAILABLE:
            self.status.setText("Áudio indisponível: instale as dependências e o PortAudio.")

    def set_filter_mode(self, mode):
        self.filter_mode = mode
        self.reset_noise_floor()

    def reset_noise_floor(self, *_):
        self.noise_floor = 0.002

    def threshold(self):
        # Higher sensitivity means a lower amplitude is enough to count as speech.
        base = 0.005 + (100.0 - self.sensitivity.value()) * 0.0008
        if self.filter_mode == "Corte grave + gate adaptativo":
            return max(base, self.noise_floor * 2.4 + 0.003)
        return base

    def audio_callback(self, indata, frames, callback_time, status):
        try:
            samples = np.asarray(indata[:, 0], dtype=np.float32)
            if self.filter_mode in ("Corte grave (80 Hz)", "Corte grave + gate adaptativo"):
                # Lightweight one-pole high-pass filter to reject rumble and handling noise.
                sample_rate = float(self.stream.samplerate) if self.stream else 48000.0
                alpha = math.exp(-2.0 * math.pi * 80.0 / sample_rate)
                out = np.empty_like(samples)
                px, py = self.prev_x, self.prev_y
                for i, x in enumerate(samples):
                    y = alpha * (py + float(x) - px)
                    out[i] = y; px = float(x); py = y
                self.prev_x, self.prev_y = px, py
                samples = out
            rms = float(np.sqrt(np.mean(samples * samples))) if samples.size else 0.0
            self.latest_level = rms
            if self.filter_mode == "Corte grave + gate adaptativo":
                # Calibrate the room briefly, then adapt only while speech is inactive.
                if time.monotonic() < self.calibrate_until:
                    self.noise_floor = self.noise_floor * 0.92 + rms * 0.08
                elif not self.voice_active and rms < max(self.noise_floor * 2.5, self.noise_floor + 0.01):
                    self.noise_floor = self.noise_floor * 0.97 + rms * 0.03
        except Exception:
            self.latest_level = 0.0

    def toggle(self):
        if self.stream is not None:
            self.timer.stop()
            try:
                self.stream.stop(); self.stream.close()
            except Exception:
                pass
            self.stream = None
            self.voice_active = False
            self.main.set_speech_active(False)
            self.start_button.setText("Iniciar microfone")
            self.status.setText("Detecção de fala desligada")
            self.latest_level = 0.0
            return
        if not AUDIO_AVAILABLE:
            QMessageBox.warning(self, "Áudio indisponível",
                "Não foi possível carregar sounddevice/NumPy. Execute ./run.sh e instale PortAudio com: sudo pacman -S portaudio")
            return
        try:
            device_id = self.device.currentData()
            if device_id is None:
                info = sd.query_devices(kind="input")
            else:
                info = sd.query_devices(device_id, "input")
            sample_rate = int(info.get("default_samplerate") or 48000)
            self.stream = sd.InputStream(device=device_id, samplerate=sample_rate, channels=1,
                blocksize=max(256, int(sample_rate * 0.02)), dtype="float32", callback=self.audio_callback)
            self.noise_floor = 0.002
            self.calibrate_until = time.monotonic() + 1.0
            self.prev_x = 0.0; self.prev_y = 0.0
            self.stream.start()
            self.timer.start(40)
            self.start_button.setText("Parar microfone")
            self.status.setText(f"Ouvindo: {info.get('name', 'microfone')}")
        except Exception as exc:
            self.stream = None
            QMessageBox.warning(self, "Microfone", f"Não foi possível iniciar o microfone:\n{exc}")

    def poll_voice(self):
        now = time.monotonic()
        level = self.latest_level
        loud = level >= self.threshold()
        if loud:
            self.last_voice_time = now
            self.loud_frames += 1
            if self.loud_frames >= 2:
                self.voice_active = True
        else:
            self.loud_frames = 0
            if self.voice_active and now - self.last_voice_time >= self.hold.value():
                self.voice_active = False
        self.main.set_speech_active(self.voice_active)
        self.level_label.setText(f"Nível do microfone: {min(100, level * 500):.0f}% | limite: {self.threshold():.3f}")
        self.status.setText("FALA DETECTADA — camadas de voz ativas" if self.voice_active else "Silêncio / aguardando fala")

    def closeEvent(self, event):
        if self.stream is not None:
            self.toggle()
        super().closeEvent(event)


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("VTube Layers — Editor 2D")
        self.resize(1450, 900)
        self.layers = []
        self.bone_edit_mode = False
        self.project_path = None
        self.speech_active = False
        self.animation_clock = 0.0
        self.last_animation_time = time.monotonic()
        self.last_tracking_sample = None
        self.last_tracking_time = 0.0
        self.head_velocity_x = 0.0
        self.head_velocity_y = 0.0
        self.head_acceleration_x = 0.0
        self.head_acceleration_y = 0.0
        self.head_roll = 0.0
        self._last_transform_control_x = None
        self._last_transform_control_y = None
        self.animation_timer = QTimer(self)
        self.animation_timer.timeout.connect(self.update_animations)
        self.animation_timer.start(33)
        self.scene = QGraphicsScene(self)
        self.scene.setSceneRect(-700, -550, 1400, 1100)
        self.view = AvatarView(self.scene, self)
        self._build_ui(); self._build_menu()
        self.change_background(self.background_mode.currentText())
        self.setStyleSheet("""
            QMainWindow, QWidget { background:#282c34; color:#e6e6e6; }
            QGroupBox { border:1px solid #454b57; border-radius:6px; margin-top:10px; padding:8px; }
            QGroupBox::title { subcontrol-origin:margin; left:10px; padding:0 4px; }
            QPushButton { background:#3b4252; border:1px solid #555e70; padding:6px 9px; border-radius:5px; }
            QPushButton:hover { background:#4c566a; }
            QListWidget { background:#20232b; border:1px solid #454b57; }
            QDoubleSpinBox, QComboBox { background:#20232b; border:1px solid #555e70; padding:4px; }
        """)

    def _build_ui(self):
        splitter = QSplitter()
        splitter.addWidget(self.view)
        right = QWidget(); layout = QVBoxLayout(right)
        buttons = QHBoxLayout()
        add = QPushButton("＋ Importar PNG/GIF"); add.clicked.connect(self.import_files)
        remove = QPushButton("Remover"); remove.clicked.connect(self.remove_layer)
        rename = QPushButton("Renomear"); rename.clicked.connect(self.rename_layer)
        buttons.addWidget(add); buttons.addWidget(remove); buttons.addWidget(rename)
        layout.addLayout(buttons)
        duplicate_buttons = QHBoxLayout()
        duplicate = QPushButton("Duplicar camada")
        duplicate.setToolTip("Cria uma cópia independente da camada selecionada (Ctrl+D).")
        duplicate.clicked.connect(lambda: self.duplicate_selected_layers(False))
        duplicate_edge = QPushButton("Duplicar + variar bordas")
        duplicate_edge.setToolTip("Cria uma cópia com pequenas diferenças locais nos contornos (Ctrl+Shift+D).")
        duplicate_edge.clicked.connect(lambda: self.duplicate_selected_layers(True))
        duplicate_buttons.addWidget(duplicate); duplicate_buttons.addWidget(duplicate_edge)
        layout.addLayout(duplicate_buttons)
        background_box = QGroupBox("Fundo do canvas")
        bg_layout = QFormLayout(background_box)
        self.background_mode = QComboBox()
        self.background_mode.addItems(["Verde chroma", "Cinza escuro", "Preto"])
        self.background_mode.currentTextChanged.connect(self.change_background)
        bg_layout.addRow("Cor", self.background_mode)
        layout.addWidget(background_box)
        layout.addWidget(QLabel("Camadas — arraste para reordenar"))
        self.layer_list = LayerList(self)
        self.layer_list.setSelectionMode(QAbstractItemView.ExtendedSelection)
        self.layer_list.setSelectionBehavior(QAbstractItemView.SelectRows)
        self.layer_list.setToolTip(
            "Shift + clique: selecionar intervalo\n"
            "Ctrl + clique: adicionar/remover camada da seleção\n"
            "Ctrl + A: selecionar todas (com foco nesta lista)\n"
            "Esc: limpar seleção"
        )
        self.layer_list.currentRowChanged.connect(self.select_layer)
        self.layer_list.itemSelectionChanged.connect(self.on_layer_selection_changed)
        self.layer_list.itemChanged.connect(self.layer_visibility_changed)
        layout.addWidget(self.layer_list, 1)
        self.selection_info = QLabel("Nenhuma camada selecionada")
        self.selection_info.setWordWrap(True)
        self.selection_info.setStyleSheet("color:#aeb8c7;font-size:11px;padding:3px")
        layout.addWidget(self.selection_info)
        selection_help = QLabel(
            "Shift + clique seleciona um intervalo; Ctrl + clique adiciona ou remove partes. "
            "Ctrl + A seleciona todas e Esc limpa a seleção. Ao editar uma propriedade, "
            "ela é aplicada a todas as camadas selecionadas."
        )
        selection_help.setWordWrap(True)
        selection_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        layout.addWidget(selection_help)
        order = QHBoxLayout()
        up = QPushButton("↑ Subir"); up.clicked.connect(lambda: self.move_layer(-1))
        down = QPushButton("↓ Descer"); down.clicked.connect(lambda: self.move_layer(1))
        order.addWidget(up); order.addWidget(down); layout.addLayout(order)

        transform = QGroupBox("Transformar parte")
        tf = QFormLayout(transform)
        self.role = QComboBox(); self.role.addItems(ROLES); self.role.currentTextChanged.connect(self.set_role)
        self.x = self.spin(-4000, 4000, 0); self.y = self.spin(-4000, 4000, 0)
        self.scale = self.spin(0.02, 20, 1, 3, 0.05); self.rotation = self.spin(-360, 360, 0, 1)
        self.opacity = self.spin(0, 1, 1, 2, 0.05)
        for w in (self.x, self.y, self.scale, self.rotation, self.opacity): w.valueChanged.connect(self.update_transform)
        tf.addRow("Tipo de parte", self.role); tf.addRow("X", self.x); tf.addRow("Y", self.y)
        tf.addRow("Escala", self.scale); tf.addRow("Rotação", self.rotation); tf.addRow("Opacidade", self.opacity)
        layout.addWidget(transform)

        sprite_box = QGroupBox("Imagem / sprite da camada")
        sprite_layout = QVBoxLayout(sprite_box)
        self.replace_sprite_button = QPushButton("Trocar imagem da camada")
        self.replace_sprite_button.setEnabled(False)
        self.replace_sprite_button.clicked.connect(self.replace_selected_layer_image)
        self.sprite_info_label = QLabel("Selecione uma camada para trocar sua imagem.")
        self.sprite_info_label.setWordWrap(True)
        self.sprite_info_label.setStyleSheet("color:#aeb8c7;font-size:11px")
        sprite_layout.addWidget(self.replace_sprite_button)
        sprite_layout.addWidget(self.sprite_info_label)
        layout.addWidget(sprite_box)

        bones = QGroupBox("Rig / ossos da camada")
        bf = QFormLayout(bones)
        self.bone_info_label = QLabel("Selecione uma camada para criar seu osso.")
        self.bone_info_label.setWordWrap(True)
        self.bone_info_label.setStyleSheet("color:#aeb8c7;font-size:11px")
        self.bone_edit_button = QPushButton("Criar / editar ossos")
        self.bone_edit_button.clicked.connect(self.toggle_bone_editing)
        self.bone_remove_button = QPushButton("Remover osso")
        self.bone_remove_button.setEnabled(False)
        self.bone_remove_button.clicked.connect(self.remove_selected_bone)
        bone_help = QLabel(
            "O ponto amarelo é a articulação; o azul indica a direção da parte. "
            "Arraste os dois no canvas. O tipo da camada (cabeça, olho, boca etc.) "
            "define a configuração inicial e a direção do osso orienta o movimento."
        )
        bone_help.setWordWrap(True)
        bone_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        bf.addRow(self.bone_info_label)
        bf.addRow(self.bone_edit_button)
        bf.addRow(self.bone_remove_button)
        bf.addRow(bone_help)
        layout.addWidget(bones)

        motion = QGroupBox("Movimento / limites")
        mf = QFormLayout(motion)
        self.sensitivity = self.spin(0, 5, 1, 2, 0.05)
        self.move_x = self.spin(0, 500, 35, 1); self.move_y = self.spin(0, 500, 25, 1)
        self.open_amount = self.spin(0, 3, 1, 2, 0.05); self.close_amount = self.spin(0, 3, 0, 2, 0.05)
        self.track_signal = QComboBox(); self.track_signal.addItems([
            "Automático pela parte",
            "Olhar esquerdo X + Y", "Olhar direito X + Y", "Olhar ambos X + Y",
            "Olhar esquerdo X", "Olhar esquerdo Y", "Olhar direito X", "Olhar direito Y",
            "Olho esquerdo abrir/fechar", "Olho direito abrir/fechar", "Ambos olhos abrir/fechar",
            "Boca abrir/fechar", "Sobrancelha subir/descer", "Cabeça esquerda/direita",
            "Cabeça cima/baixo", "Inclinação da cabeça", "Virar cabeça esquerda/direita"])
        self.track_axis = QComboBox(); self.track_axis.addItems([
            "Posição X + Y", "Posição X", "Posição Y", "Rotação", "Escala",
            "Perspectiva lateral", "Perspectiva pelo osso", "Movimento pelo osso"])
        self.signal_min = self.spin(-2, 2, -1, 2, .05); self.signal_max = self.spin(-2, 2, 1, 2, .05)
        self.output_min = self.spin(-1000, 1000, -25, 1); self.output_max = self.spin(-1000, 1000, 25, 1)
        self.stretch_mode = QComboBox(); self.stretch_mode.addItems([
            "Nenhum", "Esticar horizontal (X)", "Esticar vertical (Y)",
            "Elástico horizontal (X aumenta / Y comprime)",
            "Elástico vertical (Y aumenta / X comprime)",
            "Esmagar horizontal (X diminui)",
            "Esmagar vertical (Y diminui)",
            "Elástico inverso horizontal (X comprime / Y aumenta)",
            "Elástico inverso vertical (Y comprime / X aumenta)"])
        self.stretch_amount = self.spin(0, 200, 30, 0, 1)
        self.head_perspective_amount = self.spin(0, 300, 160, 0, 5)
        self.head_perspective_amount.setToolTip(
            "Controla quanto a camada Cabeça estreita e inclina ao virar. "
            "0 desativa a deformação; 100 é intensidade normal e 160 é o valor inicial reforçado."
        )
        self.squash_lock_position = QCheckBox("Esmagar sem mover a camada")
        self.squash_lock_position.setToolTip(
            "Quando a deformação comprime um eixo, ignora posição, rotação e escala facial desta camada. "
            "Ela ainda acompanha a camada-pai se estiver conectada. O pivô fica fixo durante o esmagamento."
        )
        self.squash_lock_position.setChecked(True)
        self.tracking_stability = self.spin(0, 100, 70, 0, 5)
        self.motion_smoothing = self.spin(0, 1.5, 0.12, 2, 0.01)
        self.return_smoothing = self.spin(0, 2.0, 0.22, 2, 0.01)
        self.min_x = self.spin(-1000, 1000, -35); self.max_x = self.spin(-1000, 1000, 35)
        self.min_y = self.spin(-1000, 1000, -20); self.max_y = self.spin(-1000, 1000, 20)
        for w in (self.sensitivity, self.move_x, self.move_y, self.open_amount, self.close_amount,
                  self.min_x, self.max_x, self.min_y, self.max_y, self.signal_min, self.signal_max,
                  self.output_min, self.output_max, self.stretch_amount,
                  self.head_perspective_amount, self.tracking_stability,
                  self.motion_smoothing, self.return_smoothing):
            w.valueChanged.connect(self.update_motion_settings)
        self.track_signal.currentTextChanged.connect(self.on_track_signal_changed)
        self.track_axis.currentTextChanged.connect(self.update_motion_settings)
        self.stretch_mode.currentTextChanged.connect(self.update_motion_settings)
        self.squash_lock_position.toggled.connect(self.update_motion_settings)
        mf.addRow("Controlar com", self.track_signal); mf.addRow("Aplicar como", self.track_axis)
        gaze_help = QLabel(
            "Para mover os olhos em duas direções, escolha Olhar esquerdo/direito/ambos X + Y "
            "e aplique como Posição X + Y. Escolha Posição X ou Posição Y para travar o outro eixo. "
            "Movimento horizontal e Movimento vertical controlam a distância máxima de cada eixo. "
            "A estabilidade anti-tremedeira suaviza pequenas oscilações da íris. " 
            "Na camada Cabeça, o modo automático usa a virada do rosto e Perspectiva lateral " 
            "afina/inclina a imagem sem girar nem deslocar a camada."
        )
        gaze_help.setWordWrap(True); gaze_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        mf.addRow(gaze_help)
        mf.addRow("Entrada mínima", self.signal_min); mf.addRow("Entrada máxima", self.signal_max)
        mf.addRow("Saída mínima", self.output_min); mf.addRow("Saída máxima", self.output_max)
        stretch_help = QLabel("Estica a própria imagem conforme o sinal em Controlar com. Ex.: Boca abrir/fechar + Esticar vertical faz a boca crescer ao abrir. Em sinais de abertura, o padrão é 0 = fechado e 1 = aberto.")
        stretch_help.setWordWrap(True); stretch_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        mf.addRow(stretch_help)
        mf.addRow("Deformação", self.stretch_mode)
        mf.addRow("Intensidade do esticamento / esmagamento", self.stretch_amount)
        mf.addRow("Força da perspectiva da cabeça (%)", self.head_perspective_amount)
        mf.addRow(self.squash_lock_position)
        mf.addRow("Estabilidade anti-tremedeira (%)", self.tracking_stability)
        mf.addRow("Suavidade ao mover (segundos)", self.motion_smoothing)
        mf.addRow("Suavidade ao voltar (segundos)", self.return_smoothing)
        mf.addRow("Sensibilidade", self.sensitivity)
        mf.addRow("Movimento horizontal", self.move_x); mf.addRow("Movimento vertical", self.move_y)
        mf.addRow("Quanto abre / sobe", self.open_amount); mf.addRow("Quanto fecha / desce", self.close_amount)
        mf.addRow("Limite X mínimo", self.min_x); mf.addRow("Limite X máximo", self.max_x)
        mf.addRow("Limite Y mínimo", self.min_y); mf.addRow("Limite Y máximo", self.max_y)
        layout.addWidget(motion)

        behavior = QGroupBox("Fala e animação da camada")
        bf = QFormLayout(behavior)
        self.voice_mode = QComboBox()
        self.voice_mode.addItems(["Normal", "Mostrar quando falar", "Ocultar quando falar"])
        self.voice_mode.currentTextChanged.connect(self.update_layer_behavior)
        self.voice_smoothing = self.spin(0, 1.5, 0.12, 2, 0.01)
        self.voice_smoothing.valueChanged.connect(self.update_layer_behavior)
        self.animation = QComboBox()
        self.animation.addItems(["Nenhuma", "Pulinho", "Aumentar claridade", "Pulinho + claridade"])
        self.animation.currentTextChanged.connect(self.update_layer_behavior)
        self.animation_amount = self.spin(0, 100, 20, 0, 1)
        self.animation_amount.valueChanged.connect(self.update_layer_behavior)
        bf.addRow("Troca por voz", self.voice_mode)
        bf.addRow("Suavidade da troca por voz (segundos)", self.voice_smoothing)
        bf.addRow("Animação", self.animation)
        bf.addRow("Intensidade", self.animation_amount)
        layout.addWidget(behavior)

        boil = QGroupBox("Line Boil — linha viva / tremida")
        blf = QFormLayout(boil)
        self.boil_mode = QComboBox()
        self.boil_mode.addItems([
            "Desligado",
            "Linha tremida (bordas)",
            "Desenho inteiro (micro ondulação)",
        ])
        self.boil_frames_count = self.spin(1, 8, 1, 0, 1)
        self.boil_intensity = self.spin(0.1, 3.0, 0.8, 1, 0.1)
        self.boil_fps = self.spin(1, 24, 6, 1, 1)
        self.boil_mode.currentTextChanged.connect(self.update_boil_settings)
        self.boil_frames_count.valueChanged.connect(self.update_boil_settings)
        self.boil_intensity.valueChanged.connect(self.update_boil_settings)
        self.boil_fps.valueChanged.connect(self.update_boil_settings)
        blf.addRow("Efeito", self.boil_mode)
        blf.addRow("Quadros alternativos", self.boil_frames_count)
        blf.addRow("Intensidade da linha (pixels)", self.boil_intensity)
        blf.addRow("Velocidade (FPS)", self.boil_fps)
        boil_help = QLabel(
            "O Line Boil cria automaticamente camadas de desenho alternativas, alinhadas à original, "
            "e alterna a visibilidade: original → cópia 1 → ... → original, conforme o FPS. "
            "Com 1 quadro alternativo, são duas camadas visuais (original e cópia). "
            "As cópias ficam vinculadas à camada-base e acompanham seus movimentos, pivô e conexões. "
            "Use PNG; GIF mantém sua própria animação."
        )
        boil_help.setWordWrap(True)
        boil_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        blf.addRow(boil_help)
        layout.addWidget(boil)

        edge_copy = QGroupBox("Cópia com variação de contorno")
        ecf = QFormLayout(edge_copy)
        self.copy_edge_enabled = QCheckBox("Aplicar pequena variação nas bordas desta camada")
        self.copy_edge_intensity = self.spin(0.1, 4.0, 0.9, 1, 0.1)
        self.copy_edge_randomize = QPushButton("Sortear outra variação")
        self.copy_edge_enabled.toggled.connect(self.update_copy_edge_settings)
        self.copy_edge_intensity.valueChanged.connect(self.update_copy_edge_settings)
        self.copy_edge_randomize.clicked.connect(self.randomize_copy_edge_variation)
        ecf.addRow(self.copy_edge_enabled)
        ecf.addRow("Intensidade da borda (px)", self.copy_edge_intensity)
        ecf.addRow(self.copy_edge_randomize)
        edge_copy_help = QLabel(
            "Crie uma cópia da camada e ative esta opção nela. A imagem continua no mesmo lugar, "
            "mas os contornos sofrem pequenas deformações locais e determinísticas, como dois "
            "desenhos quase iguais no Krita. Aumente a intensidade para deixar a diferença mais "
            "visível. A opção não desloca a camada inteira; funciona em PNG estático."
        )
        edge_copy_help.setWordWrap(True)
        edge_copy_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        ecf.addRow(edge_copy_help)
        layout.addWidget(edge_copy)

        connection = QGroupBox("Conectar camada a outra")
        cf = QFormLayout(connection)
        self.parent_layer_combo = QComboBox()
        self.parent_layer_combo.addItem("Sem conexão", "")
        self.parent_layer_combo.currentIndexChanged.connect(self.update_layer_parent)
        cf.addRow("Esta camada acompanha", self.parent_layer_combo)
        connection_help = QLabel("Escolha, por exemplo, Cabeça como pai do cabelo. A camada conectada acompanha posição, rotação e escala do pai, mas mantém pivô e física próprios. Isso evita que a parte se solte do corpo.")
        connection_help.setWordWrap(True)
        connection_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        cf.addRow(connection_help)
        layout.addWidget(connection)

        physics = QGroupBox("Física por camada")
        phf = QFormLayout(physics)
        self.physics_mode = QComboBox()
        self.physics_mode.addItems(["Desligada", "Cabelo", "Franja", "Roupa", "Acessório", "Cauda", "Personalizada"])
        self.physics_action = QComboBox()
        self.physics_action.addItems(["Automático", "Balanço rotacional", "Atraso horizontal",
                                      "Atraso vertical", "Balanço + deslocamento"])
        self.physics_intensity = self.spin(0, 250, 100, 0, 5)
        self.physics_stiffness = self.spin(1, 60, 18, 1, 1)
        self.physics_damping = self.spin(0.1, 30, 6, 1, 0.5)
        self.physics_max_angle = self.spin(0, 90, 28, 1, 1)
        self.physics_max_offset = self.spin(0, 100, 16, 1, 1)
        self.physics_mode.currentTextChanged.connect(self.physics_profile_changed)
        self.physics_action.currentTextChanged.connect(self.update_physics_settings)
        for w in (self.physics_intensity, self.physics_stiffness, self.physics_damping,
                  self.physics_max_angle, self.physics_max_offset):
            w.valueChanged.connect(self.update_physics_settings)
        phf.addRow("Função da camada", self.physics_mode)
        phf.addRow("Movimento", self.physics_action)
        phf.addRow("Intensidade", self.physics_intensity)
        phf.addRow("Elasticidade", self.physics_stiffness)
        phf.addRow("Amortecimento", self.physics_damping)
        phf.addRow("Limite de rotação", self.physics_max_angle)
        phf.addRow("Limite de deslocamento", self.physics_max_offset)
        physics_help = QLabel("A física não procura nem rastreia o cabelo. Ela usa a aceleração e a inclinação da cabeça detectadas pela webcam; a camada reage como uma mola em torno do pivô amarelo. Ajuste o pivô na raiz do cabelo, franja ou acessório.")
        physics_help.setWordWrap(True)
        physics_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        phf.addRow(physics_help)
        layout.addWidget(physics)

        pivot = QGroupBox("Pivô / articulação")
        pf = QFormLayout(pivot)
        self.pivot_x = self.spin(-4000, 4000, 0); self.pivot_y = self.spin(-4000, 4000, 0)
        self.pivot_x.valueChanged.connect(self.update_pivot); self.pivot_y.valueChanged.connect(self.update_pivot)
        pf.addRow("Pivô X", self.pivot_x); pf.addRow("Pivô Y", self.pivot_y)
        layout.addWidget(pivot)
        move_help = QLabel("Mover: arraste a parte no canvas ou use ← ↑ → ↓. Segure Shift para mover 10 px. O círculo amarelo é o pivô e também pode ser arrastado.")
        move_help.setWordWrap(True); move_help.setStyleSheet("color:#aeb8c7;font-size:11px")
        layout.addWidget(move_help)
        scroll = QScrollArea(); scroll.setWidgetResizable(True); scroll.setWidget(right)
        splitter.addWidget(scroll); splitter.setSizes([950, 440]); self.setCentralWidget(splitter)

        dock = QDockWidget("Webcam / rastreamento facial", self)
        self.camera_panel = CameraPanel(self); dock.setWidget(self.camera_panel)
        self.addDockWidget(Qt.BottomDockWidgetArea, dock)
        self.voice_panel = VoicePanel(self)
        voice_dock = QDockWidget("Microfone / detecção de fala", self)
        voice_dock.setWidget(self.voice_panel)
        self.addDockWidget(Qt.BottomDockWidgetArea, voice_dock)
        self.tabifyDockWidget(dock, voice_dock)
        self.statusBar().showMessage("Arraste partes e pivôs. Ctrl+S salva o projeto.")

    def change_background(self, mode):
        colors = {"Verde chroma": "#00ff00", "Cinza escuro": "#20232b", "Preto": "#000000"}
        self.view.setBackgroundBrush(QColor(colors.get(mode, "#00ff00")))

    def spin(self, lo, hi, value, decimals=0, step=1):
        s = QDoubleSpinBox(); s.setRange(lo, hi); s.setValue(value); s.setDecimals(decimals); s.setSingleStep(step)
        return s

    def _build_menu(self):
        menu = self.menuBar().addMenu("Arquivo")
        for label, fn, shortcut in [("Novo projeto", self.new_project, "Ctrl+N"), ("Abrir projeto", self.open_project, "Ctrl+O"),
            ("Salvar projeto", self.save_project, "Ctrl+S"), ("Salvar projeto como", self.save_project_as, "Ctrl+Shift+S"),
            ("Importar PNG/GIF", self.import_files, "Ctrl+I")]:
            a = QAction(label, self); a.triggered.connect(fn); a.setShortcut(shortcut); menu.addAction(a)
        lm = self.menuBar().addMenu("Camada")
        duplicate = QAction("Duplicar camada", self)
        duplicate.setShortcut("Ctrl+D")
        duplicate.triggered.connect(lambda: self.duplicate_selected_layers(False))
        lm.addAction(duplicate)
        duplicate_edges = QAction("Duplicar com variação de bordas", self)
        duplicate_edges.setShortcut("Ctrl+Shift+D")
        duplicate_edges.triggered.connect(lambda: self.duplicate_selected_layers(True))
        lm.addAction(duplicate_edges)
        vm = self.menuBar().addMenu("Visualização")
        fit = QAction("Enquadrar avatar", self); fit.triggered.connect(self.fit_view); vm.addAction(fit)

    def import_files(self):
        paths, _ = QFileDialog.getOpenFileNames(self, "Importar imagens", "", "Imagens (*.png *.gif)")
        for path in paths: self.add_layer(path)

    def add_layer(self, path, data=None):
        data = data or {}
        path = str(Path(path).resolve()); pix = QPixmap(path)
        if pix.isNull():
            QMessageBox.warning(self, "Arquivo inválido", f"Não foi possível abrir:\n{path}"); return None
        is_gif = path.lower().endswith(".gif")
        if data.get("copy_edge_variation", False) and not is_gif:
            pix = self.create_edge_variant_pixmap(
                pix, float(data.get("copy_edge_intensity", 0.9)),
                int(data.get("copy_edge_seed", 0)) or 1
            )
        item = LayerPixmapItem(pix, self); item.setFlags(QGraphicsPixmapItem.ItemIsMovable | QGraphicsPixmapItem.ItemIsSelectable)
        item.setTransformationMode(Qt.SmoothTransformation); item.setOffset(-pix.width()/2, -pix.height()/2)
        self.scene.addItem(item)
        layer = AvatarLayer(path, item, self, data)
        self.layers.append(layer)
        if path.lower().endswith(".gif"):
            movie = QMovie(path); movie.setCacheMode(QMovie.CacheAll); layer.movie = movie
            movie.frameChanged.connect(lambda frame, l=layer, m=movie: l.item.setPixmap(m.currentPixmap()))
            movie.start()
        else:
            self.generate_boil_frames(layer)
        li = QListWidgetItem(layer.name); li.setFlags(li.flags() | Qt.ItemIsUserCheckable)
        li.setData(Qt.UserRole, layer.uid)
        li.setCheckState(Qt.Checked if layer.visible else Qt.Unchecked)
        self.layer_list.addItem(li)
        self.layer_list.setCurrentItem(li, QItemSelectionModel.ClearAndSelect)
        self.refresh_z_order(); self.apply_voice_visibility()
        self.statusBar().showMessage(f"Importado: {layer.name}", 2500)
        return layer

    def replace_selected_layer_image(self):
        """Replace only the selected layer's source image, preserving its transforms and rig."""
        layer = self.selected()
        if layer is None:
            return
        path, _ = QFileDialog.getOpenFileName(
            self, "Trocar imagem da camada", str(Path(layer.path).parent),
            "Imagens (*.png *.gif)"
        )
        if not path:
            return
        path = str(Path(path).resolve())
        pixmap = QPixmap(path)
        if pixmap.isNull():
            QMessageBox.warning(self, "Imagem inválida", f"Não foi possível abrir:\n{path}")
            return

        if layer.movie is not None:
            layer.movie.stop()
            layer.movie.deleteLater()
            layer.movie = None
        self.clear_boil_variant_items(layer)
        layer.boil_frames = []
        layer.boil_last_frame = -1

        layer.path = path
        layer.name = Path(path).name
        layer.is_gif = path.lower().endswith(".gif")
        if layer.copy_edge_variation and not layer.is_gif:
            pixmap = self.create_edge_variant_pixmap(
                pixmap, layer.copy_edge_intensity, layer.copy_edge_seed or 1
            )
        layer.original_pixmap = QPixmap(pixmap)
        layer.item.setPixmap(pixmap)
        layer.item.setOffset(-pixmap.width() / 2, -pixmap.height() / 2)

        if layer.is_gif:
            movie = QMovie(path)
            movie.setCacheMode(QMovie.CacheAll)
            layer.movie = movie
            movie.frameChanged.connect(
                lambda frame, l=layer, m=movie: l.item.setPixmap(m.currentPixmap())
            )
            movie.start()
        else:
            self.generate_boil_frames(layer)

        row = self.layers.index(layer)
        list_item = self.layer_list.item(row)
        if list_item is not None:
            list_item.setText(layer.name)
        self.refresh_z_order()
        self.statusBar().showMessage(
            f"Imagem da camada atualizada: {layer.name}", 3500
        )

    def duplicate_selected_layers(self, vary_edges=False):
        """Duplicate selected layer(s), optionally giving the copy a new contour drawing."""
        sources = list(self.selected_layers_for_edit())
        if not sources:
            QMessageBox.information(self, "Duplicar camada", "Selecione uma camada primeiro.")
            return
        if vary_edges and not BOIL_AVAILABLE:
            QMessageBox.warning(
                self, "Variação de bordas indisponível",
                "A variação de contorno precisa de OpenCV e NumPy. Execute ./run.sh para instalar as dependências."
            )
            return
        created = []
        for source in sources:
            entry = next(
                (item for item in self.project_data()["layers"] if item["layer_id"] == source.uid),
                None
            )
            if entry is None:
                continue
            entry = dict(entry)
            entry["layer_id"] = str(uuid.uuid4())
            entry["name"] = f"{source.name} (cópia)"
            entry["parent_layer_id"] = source.parent_uid
            entry["copy_edge_variation"] = bool(vary_edges and not source.is_gif)
            entry["copy_edge_intensity"] = 0.9
            entry["copy_edge_seed"] = uuid.uuid4().int & 0x7FFFFFFF
            if vary_edges and source.is_gif:
                self.statusBar().showMessage(
                    f"{source.name}: GIF duplicado sem variação estática de bordas.", 5000
                )
            duplicate = self.add_layer(source.path, entry)
            if duplicate is not None:
                # Live duplicates must restore the actual QGraphicsItem parent
                # now (not only after reopening the .vtl project).
                duplicate_parent = self.layer_by_uid(source.parent_uid)
                if duplicate_parent is not None:
                    self.set_layer_parent(
                        duplicate, duplicate_parent, show_errors=False, preserve_scene=False
                    )
                created.append(duplicate)
        if created:
            self.layer_list.clearSelection()
            last_created_item = None
            for layer in created:
                layer_item = next(
                    (self.layer_list.item(row) for row in range(self.layer_list.count())
                     if self.layer_list.item(row).data(Qt.UserRole) == layer.uid), None
                )
                if layer_item is not None:
                    layer_item.setSelected(True)
                    last_created_item = layer_item
            if last_created_item is not None:
                self.layer_list.setCurrentItem(last_created_item)
            kind = "com variação de bordas" if vary_edges else "idêntica"
            self.statusBar().showMessage(
                f"{len(created)} cópia(s) {kind} criada(s). Você pode editar cada cópia separadamente.", 5000
            )

    @staticmethod
    def create_edge_variant_pixmap(source_pixmap, intensity=0.9, seed=1):
        """Return a stable, local contour-warped copy without moving the layer."""
        if source_pixmap.isNull() or not BOIL_AVAILABLE or intensity <= 0:
            return QPixmap(source_pixmap)
        source_image = source_pixmap.toImage().convertToFormat(QImage.Format_RGBA8888)
        width, height = source_image.width(), source_image.height()
        if width < 3 or height < 3:
            return QPixmap(source_pixmap)
        raw = boil_np.frombuffer(
            source_image.constBits(), dtype=boil_np.uint8, count=source_image.sizeInBytes()
        )
        rgba = raw.reshape(height, source_image.bytesPerLine())[:, :width * 4]
        rgba = rgba.reshape(height, width, 4).copy()
        gray = boil_cv2.cvtColor(rgba, boil_cv2.COLOR_RGBA2GRAY)
        alpha = rgba[:, :, 3]
        rgb_edges = boil_cv2.Canny(gray, 24, 76)
        alpha_edges = boil_cv2.Canny(alpha, 12, 48)
        edges = boil_np.maximum(rgb_edges, alpha_edges)
        edges = boil_cv2.dilate(edges, boil_np.ones((3, 3), boil_np.uint8), iterations=1)
        mask = boil_cv2.GaussianBlur(edges, (0, 0), 1.15).astype(boil_np.float32) / 255.0
        mask *= (alpha > 0).astype(boil_np.float32)

        rng = boil_np.random.default_rng(int(seed) & 0xFFFFFFFF)
        grid_h = max(3, min(10, int(math.ceil(height / 110.0))))
        grid_w = max(3, min(10, int(math.ceil(width / 110.0))))
        noise_x = rng.uniform(-1.0, 1.0, (grid_h, grid_w)).astype(boil_np.float32)
        noise_y = rng.uniform(-1.0, 1.0, (grid_h, grid_w)).astype(boil_np.float32)
        noise_x = boil_cv2.resize(noise_x, (width, height), interpolation=boil_cv2.INTER_CUBIC)
        noise_y = boil_cv2.resize(noise_y, (width, height), interpolation=boil_cv2.INTER_CUBIC)
        sigma = max(1.0, min(4.0, min(width, height) / 220.0))
        noise_x = boil_cv2.GaussianBlur(noise_x, (0, 0), sigma)
        noise_y = boil_cv2.GaussianBlur(noise_y, (0, 0), sigma)
        noise_x /= max(float(boil_np.max(boil_np.abs(noise_x))), 1e-6)
        noise_y /= max(float(boil_np.max(boil_np.abs(noise_y))), 1e-6)

        yy, xx = boil_np.mgrid[0:height, 0:width].astype(boil_np.float32)
        displacement = max(0.0, min(4.0, float(intensity)))
        map_x = xx + noise_x * displacement * mask
        map_y = yy + noise_y * displacement * mask
        warped = boil_cv2.remap(
            rgba, map_x, map_y, interpolation=boil_cv2.INTER_LINEAR,
            borderMode=boil_cv2.BORDER_CONSTANT, borderValue=(0, 0, 0, 0)
        )
        image = QImage(
            warped.tobytes(), width, height, int(warped.strides[0]), QImage.Format_RGBA8888
        ).copy()
        return QPixmap.fromImage(image)

    def selected(self):
        """Return the active layer, preferring the current selected list item."""
        current = self.layer_list.currentItem()
        selected_items = self.layer_list.selectedItems()
        if current is not None and current in selected_items:
            uid = current.data(Qt.UserRole)
            if uid:
                layer = self.layer_by_uid(uid)
                if layer is not None:
                    return layer
        if selected_items:
            uid = selected_items[-1].data(Qt.UserRole)
            if uid:
                layer = self.layer_by_uid(uid)
                if layer is not None:
                    return layer
            row = self.layer_list.row(selected_items[-1])
            return self.layers[row] if 0 <= row < len(self.layers) else None
        return None

    def selected_layers_for_edit(self):
        """Layers affected by inspector changes (all selected, or the active one)."""
        selected_items = self.layer_list.selectedItems()
        if not selected_items:
            layer = self.selected()
            return [layer] if layer is not None else []
        selected_uids = {item.data(Qt.UserRole) for item in selected_items}
        return [layer for layer in self.layers if layer.uid in selected_uids]

    def selected_transform_roots(self, layers=None):
        """Avoid applying a group transform twice through selected parent/child links."""
        layers = list(layers if layers is not None else self.selected_layers_for_edit())
        selected_uids = {layer.uid for layer in layers}
        roots = []
        for layer in layers:
            parent_uid = layer.parent_uid
            visited = set()
            has_selected_ancestor = False
            while parent_uid and parent_uid not in visited:
                visited.add(parent_uid)
                if parent_uid in selected_uids:
                    has_selected_ancestor = True
                    break
                parent = self.layer_by_uid(parent_uid)
                parent_uid = parent.parent_uid if parent else None
            if not has_selected_ancestor:
                roots.append(layer)
        return roots

    def refresh_selection_info(self):
        count = len(self.selected_layers_for_edit())
        if count == 0:
            self.selection_info.setText("Nenhuma camada selecionada")
        elif count == 1:
            self.selection_info.setText("1 camada selecionada")
        else:
            self.selection_info.setText(
                f"{count} camadas selecionadas — edições aplicadas em grupo"
            )
        if hasattr(self, "parent_layer_combo"):
            self.parent_layer_combo.setEnabled(count == 1)
            self.parent_layer_combo.setToolTip(
                "A conexão pai/filho é editada em uma camada por vez."
                if count != 1 else "Escolha a camada que esta parte deve acompanhar."
            )

    def on_layer_selection_changed(self):
        self.refresh_selection_info()
        active_layer = self.selected()
        if hasattr(self, "replace_sprite_button"):
            self.replace_sprite_button.setEnabled(active_layer is not None)
            self.sprite_info_label.setText(
                f"Imagem atual: {Path(active_layer.path).name}"
                if active_layer is not None else "Selecione uma camada para trocar sua imagem."
            )
        items = self.layer_list.selectedItems()
        roots = self.selected_transform_roots(self.selected_layers_for_edit())
        root_ids = {layer.uid for layer in roots}
        # Mirror list selection into the canvas. Selecting a parent and its
        # child selects only the parent graphic, so a group drag never doubles
        # the child's movement through the hierarchy.
        for layer in self.layers:
            layer.item.setSelected(layer.uid in root_ids)
        if not items:
            for layer in self.layers:
                layer.pivot_handle.setVisible(False)
                layer.set_bone_visible(False)
            return
        current = self.layer_list.currentItem()
        if current not in items:
            current = items[-1]
            row = self.layer_list.row(current)
            self.layer_list.setCurrentRow(row)
        else:
            row = self.layer_list.row(current)
        self.select_layer(row)

    def set_controls(self, widget, value):
        widget.blockSignals(True); widget.setValue(value); widget.blockSignals(False)

    def select_layer_from_canvas(self, layer, additive=False):
        """Select a clicked canvas layer; Ctrl-click toggles it in a multi-selection."""
        if layer not in self.layers:
            return
        row = self.layers.index(layer)
        item = self.layer_list.item(row)
        if item is None:
            return
        selection_model = self.layer_list.selectionModel()
        index = self.layer_list.model().index(row, 0)
        if additive:
            selection_model.select(
                index, QItemSelectionModel.Toggle | QItemSelectionModel.Rows
            )
            # Keep the clicked layer active when adding it. If Ctrl-click
            # removed the active layer, move the editor focus to a row that
            # remains selected without clearing the other selected rows.
            if item.isSelected():
                active_index = index
            else:
                remaining = self.layer_list.selectedIndexes()
                active_index = remaining[-1] if remaining else index
            selection_model.setCurrentIndex(active_index, QItemSelectionModel.NoUpdate)
            action = "adicionada à seleção" if item.isSelected() else "removida da seleção"
        else:
            self.layer_list.setCurrentItem(item, QItemSelectionModel.ClearAndSelect)
            action = "selecionada"
        self.layer_list.scrollToItem(item)
        self.statusBar().showMessage(f"Camada {action}: {layer.name}", 1800)

    def select_layer(self, row):
        if not (0 <= row < len(self.layers)): return
        l = self.layers[row]
        # Upgrade old automatic head layers once, while preserving later manual
        # choices of tracking axis when the project is reopened.
        if (l.role == "Cabeça" and l.track_signal == "Automático pela parte"
                and not l.head_perspective_migrated):
            l.track_axis = "Perspectiva lateral"
            l.head_perspective_migrated = True
        self.role.blockSignals(True); self.role.setCurrentText(l.role); self.role.blockSignals(False)
        self.track_signal.blockSignals(True); self.track_signal.setCurrentText(l.track_signal); self.track_signal.blockSignals(False)
        self.track_axis.blockSignals(True); self.track_axis.setCurrentText(l.track_axis); self.track_axis.blockSignals(False)
        self.stretch_mode.blockSignals(True); self.stretch_mode.setCurrentText(l.stretch_mode); self.stretch_mode.blockSignals(False)
        self.squash_lock_position.blockSignals(True); self.squash_lock_position.setChecked(l.squash_lock_position); self.squash_lock_position.blockSignals(False)
        self.voice_mode.blockSignals(True); self.voice_mode.setCurrentText(l.voice_mode); self.voice_mode.blockSignals(False)
        self.set_controls(self.voice_smoothing, l.voice_smoothing)
        self.animation.blockSignals(True); self.animation.setCurrentText(l.animation); self.animation.blockSignals(False)
        self.physics_mode.blockSignals(True); self.physics_mode.setCurrentText(l.physics_mode); self.physics_mode.blockSignals(False)
        self.physics_action.blockSignals(True); self.physics_action.setCurrentText(l.physics_action); self.physics_action.blockSignals(False)
        self.refresh_parent_combo(l)
        multi_selected = len(self.selected_layers_for_edit()) > 1
        self.parent_layer_combo.setEnabled(not multi_selected)
        self.parent_layer_combo.setToolTip(
            "A conexão pai/filho é editada em uma camada por vez." if multi_selected
            else "Escolha a camada que esta parte deve acompanhar."
        )
        self.set_controls(self.animation_amount, l.animation_amount)
        self.boil_mode.blockSignals(True); self.boil_mode.setCurrentText(l.boil_mode); self.boil_mode.blockSignals(False)
        self.set_controls(self.boil_frames_count, l.boil_frame_count)
        self.set_controls(self.boil_intensity, l.boil_intensity)
        self.set_controls(self.boil_fps, l.boil_fps)
        self.copy_edge_enabled.blockSignals(True)
        self.copy_edge_enabled.setChecked(l.copy_edge_variation)
        self.copy_edge_enabled.blockSignals(False)
        self.set_controls(self.copy_edge_intensity, l.copy_edge_intensity)
        self.copy_edge_enabled.setEnabled(not l.is_gif)
        self.copy_edge_intensity.setEnabled(not l.is_gif and l.copy_edge_variation)
        self.copy_edge_randomize.setEnabled(not l.is_gif)
        for w, v in [(self.head_perspective_amount,l.head_perspective_amount),
            (self.physics_intensity,l.physics_intensity),(self.physics_stiffness,l.physics_stiffness),
            (self.physics_damping,l.physics_damping),(self.physics_max_angle,l.physics_max_angle),
            (self.physics_max_offset,l.physics_max_offset),
            (self.x,l.base_pos.x()),(self.y,l.base_pos.y()),(self.scale,l.base_scale),(self.rotation,l.base_rotation),
            (self.opacity,l.opacity),(self.sensitivity,l.sensitivity),(self.move_x,l.move_x),(self.move_y,l.move_y),
            (self.open_amount,l.open_amount),(self.close_amount,l.close_amount),(self.signal_min,l.signal_min),(self.signal_max,l.signal_max),
            (self.output_min,l.output_min),(self.output_max,l.output_max),(self.stretch_amount,l.stretch_amount),
            (self.tracking_stability,l.tracking_stability),
            (self.motion_smoothing,l.motion_smoothing),(self.return_smoothing,l.return_smoothing),
            (self.min_x,l.min_x),(self.max_x,l.max_x),
            (self.min_y,l.min_y),(self.max_y,l.max_y),(self.pivot_x,l.pivot.x()),(self.pivot_y,l.pivot.y())]: self.set_controls(w,v)
        self._last_transform_control_x = l.base_pos.x()
        self._last_transform_control_y = l.base_pos.y()
        l.pivot_handle.setVisible(True)
        for other in self.layers:
            if other is not l:
                other.pivot_handle.setVisible(False)
            other.set_bone_visible(self.bone_edit_mode and other is l)
        if hasattr(self, "bone_info_label"):
            self.bone_info_label.setText(
                f"Parte selecionada: {l.role} — {l.name}. "
                + ("Osso criado. Arraste o amarelo (articulação) e o azul (direção)."
                   if l.bone_enabled else "Ainda sem osso. Clique em Criar / editar ossos.")
            )
        if hasattr(self, "bone_edit_button"):
            self.bone_edit_button.setText(
                "Finalizar edição dos ossos" if self.bone_edit_mode else "Criar / editar ossos"
            )
            self.bone_remove_button.setEnabled(self.selected() is not None and self.selected().bone_enabled)

    def sync_transform_controls(self, item):
        layer = self.selected()
        if layer and item is layer.item:
            self.sync_scene_selection_transforms()

    def sync_scene_selection_transforms(self):
        moved = []
        for layer in self.layers:
            if layer.item.isSelected():
                layer.base_pos = QPointF(
                    layer.item.x() - layer.track_dx - layer.physics_offset_x,
                    layer.item.y() - layer.track_dy - layer.animation_y - layer.physics_offset_y,
                )
                moved.append(layer)
        active = self.selected()
        if active is not None and active in moved:
            self.set_controls(self.x, active.base_pos.x())
            self.set_controls(self.y, active.base_pos.y())
            self._last_transform_control_x = active.base_pos.x()
            self._last_transform_control_y = active.base_pos.y()

    def sync_pivot_controls(self, layer):
        if layer is self.selected():
            self.set_controls(self.pivot_x,layer.pivot.x()); self.set_controls(self.pivot_y,layer.pivot.y())

    def update_transform(self, *_):
        layers = self.selected_layers_for_edit()
        active = self.selected()
        if not layers or active is None:
            return
        roots = self.selected_transform_roots(layers)
        sender = self.sender()

        # Only the property the user changed is propagated. This prevents, for
        # example, changing group opacity from overwriting every layer's scale.
        if sender is self.x:
            if self._last_transform_control_x is None:
                self._last_transform_control_x = active.base_pos.x()
            dx = self.x.value() - self._last_transform_control_x
            self._last_transform_control_x = self.x.value()
            for layer in roots:
                layer.base_pos = layer.base_pos + QPointF(dx, 0)
                self.apply_layer_pose(layer)
        elif sender is self.y:
            if self._last_transform_control_y is None:
                self._last_transform_control_y = active.base_pos.y()
            dy = self.y.value() - self._last_transform_control_y
            self._last_transform_control_y = self.y.value()
            for layer in roots:
                layer.base_pos = layer.base_pos + QPointF(0, dy)
                self.apply_layer_pose(layer)
        elif sender is self.scale:
            for layer in roots:
                layer.base_scale = self.scale.value()
                self.apply_layer_pose(layer)
        elif sender is self.rotation:
            for layer in roots:
                layer.base_rotation = self.rotation.value()
                self.apply_layer_pose(layer)
        elif sender is self.opacity:
            for layer in roots:
                layer.opacity = self.opacity.value()
                layer.item.setOpacity(layer.opacity * layer.voice_alpha)

    @staticmethod
    def infer_layer_role(name):
        """Infer a useful starting role from common Portuguese/English layer names."""
        normalized = unicodedata.normalize("NFKD", str(name)).encode("ascii", "ignore").decode().lower()
        if any(key in normalized for key in ("ambos os olhos", "both eyes", "eyes")):
            return "Ambos os olhos"
        if any(key in normalized for key in (
            "olho esquerdo", "left eye", "eye left", "left_eye", "eye_left", "eye_l"
        )):
            return "Olho esquerdo"
        if any(key in normalized for key in (
            "olho direito", "right eye", "eye right", "right_eye", "eye_right", "eye_r"
        )):
            return "Olho direito"
        if any(key in normalized for key in ("sobrancelha esquerda", "left brow", "brow_left")):
            return "Sobrancelha esquerda"
        if any(key in normalized for key in ("sobrancelha direita", "right brow", "brow_right")):
            return "Sobrancelha direita"
        if any(key in normalized for key in ("sobrancelha", "eyebrow", "brow")):
            return "Ambas as sobrancelhas"
        if any(key in normalized for key in ("boca", "mouth", "lip")):
            return "Boca"
        if any(key in normalized for key in ("cabelo", "hair", "franja")):
            return "Cabelo"
        if any(key in normalized for key in ("cabeca", "head", "rosto", "face")):
            return "Cabeça"
        if any(key in normalized for key in ("corpo", "body", "torso")):
            return "Corpo"
        return "Nenhum"

    def default_bone_points(self, layer):
        width = max(1.0, float(layer.item.pixmap().width()))
        height = max(1.0, float(layer.item.pixmap().height()))
        role = layer.role
        if role == "Cabeça":
            return QPointF(0.0, height * 0.22), QPointF(width * 0.34, height * 0.22)
        if role == "Olho esquerdo":
            return QPointF(0.0, 0.0), QPointF(-width * 0.34, 0.0)
        if role == "Olho direito":
            return QPointF(0.0, 0.0), QPointF(width * 0.34, 0.0)
        if role == "Ambos os olhos":
            return QPointF(0.0, 0.0), QPointF(width * 0.30, 0.0)
        if role in ("Sobrancelha esquerda", "Sobrancelha direita", "Ambas as sobrancelhas"):
            direction = -1.0 if role == "Sobrancelha esquerda" else 1.0
            return QPointF(0.0, height * 0.08), QPointF(direction * width * 0.30, -height * 0.08)
        if role == "Boca":
            return QPointF(0.0, 0.0), QPointF(0.0, height * 0.32)
        if role == "Cabelo":
            return QPointF(0.0, height * 0.22), QPointF(0.0, -height * 0.34)
        if role == "Corpo":
            return QPointF(0.0, -height * 0.30), QPointF(0.0, height * 0.30)
        root = QPointF(layer.pivot)
        return root, QPointF(root.x() + width * 0.25, root.y())

    def configure_bone_tracking(self, layer):
        """Choose sensible tracking defaults from the selected layer's purpose."""
        presets = {
            "Cabeça": ("Virar cabeça esquerda/direita", "Perspectiva pelo osso", -25.0, 25.0),
            "Olho esquerdo": ("Olhar esquerdo X", "Movimento pelo osso", -25.0, 25.0),
            "Olho direito": ("Olhar direito X", "Movimento pelo osso", -25.0, 25.0),
            "Boca": ("Boca abrir/fechar", "Movimento pelo osso", 0.0, 25.0),
            "Sobrancelha esquerda": ("Sobrancelha subir/descer", "Movimento pelo osso", 0.0, 25.0),
            "Sobrancelha direita": ("Sobrancelha subir/descer", "Movimento pelo osso", 0.0, 25.0),
            "Ambas as sobrancelhas": ("Sobrancelha subir/descer", "Movimento pelo osso", 0.0, 25.0),
        }
        preset = presets.get(layer.role)
        if preset:
            layer.track_signal, layer.track_axis, layer.output_min, layer.output_max = preset
            if layer.role in ("Boca", "Sobrancelha esquerda", "Sobrancelha direita", "Ambas as sobrancelhas"):
                layer.signal_min, layer.signal_max = 0.0, 1.0
        elif layer.role == "Ambos os olhos":
            layer.track_signal = "Olhar ambos X + Y"
            layer.track_axis = "Posição X + Y"

    def toggle_bone_editing(self):
        layer = self.selected()
        if layer is None:
            QMessageBox.information(self, "Rig / ossos", "Selecione uma camada primeiro.")
            return
        if self.bone_edit_mode and layer.bone_enabled:
            self.bone_edit_mode = False
            for current in self.layers:
                current.set_bone_visible(False)
            self.bone_edit_button.setText("Criar / editar ossos")
            self.bone_info_label.setText("Edição dos ossos finalizada. O rig continua salvo no projeto.")
            self.statusBar().showMessage("Edição dos ossos finalizada.", 2500)
            return

        if layer.role == "Nenhum":
            inferred = self.infer_layer_role(layer.name)
            if inferred != "Nenhum":
                layer.role = inferred
            else:
                role, accepted = QInputDialog.getItem(
                    self, "Identificar camada", "O que esta camada representa?",
                    ROLES[1:], 0, False
                )
                if not accepted:
                    return
                layer.role = role
            self.role.blockSignals(True)
            self.role.setCurrentText(layer.role)
            self.role.blockSignals(False)

        is_new_bone = not layer.bone_enabled
        if is_new_bone:
            layer.bone_root, layer.bone_tip = self.default_bone_points(layer)
            layer.bone_enabled = True
            self.configure_bone_tracking(layer)
            layer.bone_root_handle.setPos(layer.bone_root)
            layer.bone_tip_handle.setPos(layer.bone_tip)
            layer.pivot = QPointF(layer.bone_root)
            layer.item.setTransformOriginPoint(layer.pivot)
            layer.pivot_handle.setPos(layer.pivot)
        self.bone_edit_mode = True
        for current in self.layers:
            current.set_bone_visible(current is layer)
        self.bone_edit_button.setText("Finalizar edição dos ossos")
        self.bone_info_label.setText(
            f"Osso de {layer.role}: amarelo = articulação; azul = direção. "
            "Arraste os pontos no canvas para ajustar."
        )
        self.statusBar().showMessage(
            f"Osso criado para {layer.role}. Arraste a articulação amarela e a ponta azul.", 5000
        )
        self.select_layer(self.layer_list.row(self.layer_list.currentItem()))

    def remove_selected_bone(self):
        """Remove the selected layer's rig while preserving its current pivot."""
        layer = self.selected()
        if layer is None or not layer.bone_enabled:
            return

        # Preserve the current pivot as a normal layer pivot so the artwork
        # does not jump when its bone rig is removed.
        layer.bone_enabled = False
        layer.set_bone_visible(False)
        self.bone_edit_mode = False
        for current in self.layers:
            current.set_bone_visible(False)

        # Replace bone-only output modes with a useful non-bone equivalent.
        fallback_axes = {
            "Cabeça": "Perspectiva lateral",
            "Olho esquerdo": "Posição X",
            "Olho direito": "Posição X",
            "Ambos os olhos": "Posição X + Y",
            "Boca": "Posição Y",
            "Sobrancelha esquerda": "Posição Y",
            "Sobrancelha direita": "Posição Y",
            "Ambas as sobrancelhas": "Posição Y",
        }
        if layer.track_axis in ("Perspectiva pelo osso", "Movimento pelo osso"):
            layer.track_axis = fallback_axes.get(layer.role, "Posição X + Y")

        self.track_axis.blockSignals(True)
        self.track_axis.setCurrentText(layer.track_axis)
        self.track_axis.blockSignals(False)
        self.bone_edit_button.setText("Criar / editar ossos")
        self.bone_remove_button.setEnabled(False)
        self.bone_info_label.setText(
            f"Osso removido de {layer.name}. O pivô atual foi mantido."
        )
        self.statusBar().showMessage(
            f"Osso removido: {layer.name}. Pivô preservado.", 3000
        )

    def on_bone_handle_moved(self, layer, endpoint, position):
        if endpoint == "root":
            layer.bone_root = QPointF(position)
            layer.pivot = QPointF(position)
            layer.item.setTransformOriginPoint(layer.pivot)
            layer.pivot_handle.setPos(layer.pivot)
            self.sync_pivot_controls(layer)
        else:
            layer.bone_tip = QPointF(position)
        layer.update_bone_line()
        self.statusBar().showMessage(
            f"Osso de {layer.role} ajustado — {'articulação' if endpoint == 'root' else 'direção'}.",
            1800
        )

    def on_track_signal_changed(self, value):
        """Choose a suitable output axis for combined gaze or automatic head tracking."""
        if value in ("Olhar esquerdo X + Y", "Olhar direito X + Y", "Olhar ambos X + Y"):
            self.track_axis.blockSignals(True)
            self.track_axis.setCurrentText("Posição X + Y")
            self.track_axis.blockSignals(False)
        elif value == "Automático pela parte" and self.role.currentText() == "Cabeça":
            layers = self.selected_layers_for_edit()
            for layer in layers:
                if not layer.head_perspective_migrated:
                    layer.track_axis = "Perspectiva lateral"
                    layer.head_perspective_migrated = True
            active = self.selected()
            if active is not None:
                self.track_axis.blockSignals(True)
                self.track_axis.setCurrentText(active.track_axis)
                self.track_axis.blockSignals(False)
        self.update_motion_settings()

    def update_motion_settings(self, *_):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        property_widgets = {
            self.sensitivity: ("sensitivity", self.sensitivity.value()),
            self.move_x: ("move_x", self.move_x.value()),
            self.move_y: ("move_y", self.move_y.value()),
            self.open_amount: ("open_amount", self.open_amount.value()),
            self.close_amount: ("close_amount", self.close_amount.value()),
            self.min_x: ("min_x", self.min_x.value()),
            self.max_x: ("max_x", self.max_x.value()),
            self.min_y: ("min_y", self.min_y.value()),
            self.max_y: ("max_y", self.max_y.value()),
            self.track_signal: ("track_signal", self.track_signal.currentText()),
            self.track_axis: ("track_axis", self.track_axis.currentText()),
            self.signal_min: ("signal_min", self.signal_min.value()),
            self.signal_max: ("signal_max", self.signal_max.value()),
            self.output_min: ("output_min", self.output_min.value()),
            self.output_max: ("output_max", self.output_max.value()),
            self.stretch_mode: ("stretch_mode", self.stretch_mode.currentText()),
            self.stretch_amount: ("stretch_amount", self.stretch_amount.value()),
            self.head_perspective_amount: ("head_perspective_amount", self.head_perspective_amount.value()),
            self.squash_lock_position: ("squash_lock_position", self.squash_lock_position.isChecked()),
            self.tracking_stability: ("tracking_stability", self.tracking_stability.value()),
            self.motion_smoothing: ("motion_smoothing", self.motion_smoothing.value()),
            self.return_smoothing: ("return_smoothing", self.return_smoothing.value()),
        }
        changed = property_widgets.get(self.sender())
        if changed is None:
            return
        property_name, value = changed
        for layer in layers:
            setattr(layer, property_name, value)
            if property_name in ("stretch_mode", "squash_lock_position"):
                squash_mode = ("Esmagar" in layer.stretch_mode or "comprime" in layer.stretch_mode)
                if layer.squash_lock_position and squash_mode:
                    layer.target_track_dx = layer.track_dx = 0.0
                    layer.target_track_dy = layer.track_dy = 0.0
                    layer.target_track_rotation = layer.track_rotation = 0.0
                    layer.target_track_scale = layer.track_scale = 1.0
                    layer.physics_rotation = layer.physics_angular_velocity = 0.0
                    layer.physics_offset_x = layer.physics_offset_y = 0.0
                    layer.physics_velocity_x = layer.physics_velocity_y = 0.0

    def update_layer_behavior(self, *_):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        property_widgets = {
            self.voice_mode: ("voice_mode", self.voice_mode.currentText()),
            self.voice_smoothing: ("voice_smoothing", self.voice_smoothing.value()),
            self.animation: ("animation", self.animation.currentText()),
            self.animation_amount: ("animation_amount", self.animation_amount.value()),
        }
        changed = property_widgets.get(self.sender())
        if changed is None:
            return
        property_name, value = changed
        for layer in layers:
            setattr(layer, property_name, value)
        if property_name == "voice_mode":
            self.apply_voice_visibility()

    def update_boil_settings(self, *_):
        """Apply line-boil settings to all selected layers and rebuild variants."""
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        property_widgets = {
            self.boil_mode: ("boil_mode", self.boil_mode.currentText()),
            self.boil_frames_count: ("boil_frame_count", int(self.boil_frames_count.value())),
            self.boil_intensity: ("boil_intensity", self.boil_intensity.value()),
            self.boil_fps: ("boil_fps", self.boil_fps.value()),
        }
        changed = property_widgets.get(self.sender())
        if changed is None:
            return
        property_name, value = changed
        for layer in layers:
            setattr(layer, property_name, value)
            self.generate_boil_frames(layer)
        unsupported = [layer.name for layer in layers if layer.is_gif and layer.boil_mode != "Desligado"]
        if unsupported:
            names = ", ".join(unsupported[:3])
            suffix = "..." if len(unsupported) > 3 else ""
            self.statusBar().showMessage(
                f"Line Boil não é aplicado a GIF: {names}{suffix}", 5000
            )

    def clear_boil_variant_items(self, layer):
        """Remove generated alternate drawing layers without touching the source layer."""
        for variant in list(layer.boil_variant_items):
            variant.setVisible(False)
            variant.setParentItem(None)
            self.scene.removeItem(variant)
        layer.boil_variant_items.clear()
        layer.boil_blank_pixmap = QPixmap()

    def set_boil_frame(self, layer, frame_index):
        """Toggle visibility between the original artwork and generated child drawing layers."""
        if not layer.boil_frames:
            layer.item.setPixmap(layer.original_pixmap)
            layer.boil_last_frame = 0
            return
        frame_index = max(0, min(len(layer.boil_frames), int(frame_index)))
        if frame_index == 0:
            # Original drawing visible; every generated alternate is hidden.
            layer.item.setPixmap(layer.original_pixmap)
            for variant in layer.boil_variant_items:
                variant.setVisible(False)
        else:
            # Keep the original item as the transform/parent anchor (so its
            # connected children never disappear), but make its art transparent.
            # The selected generated child layer becomes the visible drawing.
            if not layer.boil_blank_pixmap.isNull():
                layer.item.setPixmap(layer.boil_blank_pixmap)
            for index, variant in enumerate(layer.boil_variant_items, start=1):
                variant.setVisible(index == frame_index)
        layer.boil_last_frame = frame_index

    def generate_boil_frames(self, layer):
        """Generate alternate PNG drawings as child layers toggled by the FPS clock."""
        self.clear_boil_variant_items(layer)
        layer.boil_frames = []
        layer.boil_last_frame = 0
        if layer.is_gif or layer.boil_mode == "Desligado":
            if not layer.is_gif:
                layer.item.setPixmap(layer.original_pixmap)
            return
        if not BOIL_AVAILABLE:
            layer.boil_mode = "Desligado"
            layer.item.setPixmap(layer.original_pixmap)
            self.statusBar().showMessage(
                "Line Boil indisponível: instale as dependências do requirements.txt.", 6000
            )
            return

        source_image = layer.original_pixmap.toImage().convertToFormat(QImage.Format_RGBA8888)
        width, height = source_image.width(), source_image.height()
        if width < 2 or height < 2:
            return
        raw = boil_np.frombuffer(
            source_image.constBits(), dtype=boil_np.uint8,
            count=source_image.sizeInBytes()
        )
        rgba = raw.reshape(height, source_image.bytesPerLine())[:, :width * 4]
        rgba = rgba.reshape(height, width, 4).copy()

        gray = boil_cv2.cvtColor(rgba, boil_cv2.COLOR_RGBA2GRAY)
        alpha = rgba[:, :, 3]
        edge_rgb = boil_cv2.Canny(gray, 22, 72)
        edge_alpha = boil_cv2.Canny(alpha, 12, 48)
        edge = boil_np.maximum(edge_rgb, edge_alpha)
        edge = boil_cv2.dilate(edge, boil_np.ones((3, 3), boil_np.uint8), iterations=1)
        edge = boil_cv2.GaussianBlur(edge, (0, 0), 1.25).astype(boil_np.float32) / 255.0
        visible = (alpha > 0).astype(boil_np.float32)

        if layer.boil_mode == "Desenho inteiro (micro ondulação)":
            strength_mask = visible * (0.18 + 0.82 * edge)
        else:
            strength_mask = edge * visible

        seed_text = layer.uid.replace("-", "")[:8]
        try:
            base_seed = int(seed_text, 16)
        except ValueError:
            base_seed = 9173
        amount = max(0.0, min(4.0, float(layer.boil_intensity)))
        count = max(1, min(8, int(layer.boil_frame_count)))
        x_grid = boil_np.tile(boil_np.arange(width, dtype=boil_np.float32), (height, 1))
        y_grid = boil_np.tile(boil_np.arange(height, dtype=boil_np.float32)[:, None], (1, width))

        for frame_index in range(count):
            rng = boil_np.random.default_rng(base_seed + (frame_index + 1) * 7919)
            grid_h = max(3, min(12, int(math.ceil(height / 150.0))))
            grid_w = max(3, min(12, int(math.ceil(width / 150.0))))
            noise_x = rng.uniform(-1.0, 1.0, (grid_h, grid_w)).astype(boil_np.float32)
            noise_y = rng.uniform(-1.0, 1.0, (grid_h, grid_w)).astype(boil_np.float32)
            noise_x = boil_cv2.resize(noise_x, (width, height), interpolation=boil_cv2.INTER_CUBIC)
            noise_y = boil_cv2.resize(noise_y, (width, height), interpolation=boil_cv2.INTER_CUBIC)
            blur_sigma = max(1.0, min(5.0, min(width, height) / 180.0))
            noise_x = boil_cv2.GaussianBlur(noise_x, (0, 0), blur_sigma)
            noise_y = boil_cv2.GaussianBlur(noise_y, (0, 0), blur_sigma)
            noise_x /= max(float(boil_np.max(boil_np.abs(noise_x))), 1e-6)
            noise_y /= max(float(boil_np.max(boil_np.abs(noise_y))), 1e-6)
            map_x = x_grid + noise_x * amount * strength_mask
            map_y = y_grid + noise_y * amount * strength_mask
            warped = boil_cv2.remap(
                rgba, map_x, map_y, interpolation=boil_cv2.INTER_LINEAR,
                borderMode=boil_cv2.BORDER_CONSTANT, borderValue=(0, 0, 0, 0)
            )
            qimg = QImage(
                warped.tobytes(), width, height, int(warped.strides[0]), QImage.Format_RGBA8888
            ).copy()
            layer.boil_frames.append(QPixmap.fromImage(qimg))

        # Generate real scene items as alternate child layers. Since they are
        # children of the source item, they inherit its parent rig, local pose,
        # scale, rotation, pivot, opacity, visibility and tracking automatically.
        offset = layer.item.offset()
        for frame_pixmap in layer.boil_frames:
            variant = QGraphicsPixmapItem(frame_pixmap, layer.item)
            variant.setOffset(offset)
            variant.setTransformationMode(Qt.SmoothTransformation)
            variant.setZValue(1)
            variant.setAcceptedMouseButtons(Qt.NoButton)
            variant.setVisible(False)
            layer.boil_variant_items.append(variant)

        # Same-sized transparent source keeps the original item as a stable
        # transform container while an alternate child layer is being shown.
        blank = QPixmap(width, height)
        blank.fill(Qt.transparent)
        layer.boil_blank_pixmap = blank
        layer.item.setPixmap(layer.original_pixmap)
        layer.boil_last_frame = 0

    def update_copy_edge_settings(self, *_):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        sender = self.sender()
        if sender is self.copy_edge_enabled:
            property_name, value = "copy_edge_variation", self.copy_edge_enabled.isChecked()
        elif sender is self.copy_edge_intensity:
            property_name, value = "copy_edge_intensity", self.copy_edge_intensity.value()
        else:
            return
        unsupported = []
        for layer in layers:
            if layer.is_gif:
                unsupported.append(layer.name)
                continue
            setattr(layer, property_name, value)
            self.rebuild_layer_source_image(layer)
        if unsupported:
            self.statusBar().showMessage(
                "Variação estática de bordas não funciona em GIF: " + ", ".join(unsupported[:3]), 5000
            )
        active = self.selected()
        if active is not None:
            self.copy_edge_intensity.setEnabled(not active.is_gif and active.copy_edge_variation)

    def randomize_copy_edge_variation(self):
        layers = [layer for layer in self.selected_layers_for_edit() if not layer.is_gif]
        if not layers:
            self.statusBar().showMessage("Selecione uma camada PNG para variar as bordas.", 4000)
            return
        for layer in layers:
            layer.copy_edge_variation = True
            layer.copy_edge_seed = uuid.uuid4().int & 0x7FFFFFFF
            self.rebuild_layer_source_image(layer)
        self.copy_edge_enabled.blockSignals(True)
        self.copy_edge_enabled.setChecked(True)
        self.copy_edge_enabled.blockSignals(False)
        self.copy_edge_intensity.setEnabled(True)
        self.statusBar().showMessage("Nova variação de contorno criada.", 3000)

    def rebuild_layer_source_image(self, layer):
        """Rebuild a PNG layer from its original file and its persistent contour copy effect."""
        base = QPixmap(layer.path)
        if base.isNull():
            self.statusBar().showMessage(f"Não foi possível reler {layer.path}", 5000)
            return
        if layer.copy_edge_variation:
            base = self.create_edge_variant_pixmap(
                base, layer.copy_edge_intensity, layer.copy_edge_seed or 1
            )
        layer.original_pixmap = QPixmap(base)
        layer.item.setPixmap(layer.original_pixmap)
        self.generate_boil_frames(layer)

    def physics_profile_changed(self, mode):
        """Apply a sensible starting rig when the layer's physical purpose changes."""
        layers = self.selected_layers_for_edit()
        if not layers: return
        presets = {
            "Desligada": ("Automático", 18, 6, 28, 16),
            "Cabelo": ("Balanço + deslocamento", 18, 6, 28, 16),
            "Franja": ("Balanço rotacional", 25, 8, 14, 7),
            "Roupa": ("Atraso vertical", 12, 5, 10, 22),
            "Acessório": ("Balanço + deslocamento", 16, 4.5, 34, 18),
            "Cauda": ("Balanço + deslocamento", 9, 3.5, 45, 28),
            "Personalizada": ("Balanço + deslocamento", 18, 6, 28, 16),
        }
        action, stiffness, damping, angle, offset = presets.get(mode, presets["Personalizada"])
        self.physics_action.blockSignals(True); self.physics_action.setCurrentText(action); self.physics_action.blockSignals(False)
        for widget, value in ((self.physics_stiffness, stiffness), (self.physics_damping, damping),
                              (self.physics_max_angle, angle), (self.physics_max_offset, offset)):
            self.set_controls(widget, value)
        for layer in layers:
            layer.physics_mode = mode
            layer.physics_action = action
            layer.physics_stiffness = stiffness
            layer.physics_damping = damping
            layer.physics_max_angle = angle
            layer.physics_max_offset = offset

    def update_physics_settings(self, *_):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        property_widgets = {
            self.physics_action: ("physics_action", self.physics_action.currentText()),
            self.physics_intensity: ("physics_intensity", self.physics_intensity.value()),
            self.physics_stiffness: ("physics_stiffness", self.physics_stiffness.value()),
            self.physics_damping: ("physics_damping", self.physics_damping.value()),
            self.physics_max_angle: ("physics_max_angle", self.physics_max_angle.value()),
            self.physics_max_offset: ("physics_max_offset", self.physics_max_offset.value()),
        }
        changed = property_widgets.get(self.sender())
        if changed is None:
            return
        property_name, value = changed
        for layer in layers:
            setattr(layer, property_name, value)

    def layer_by_uid(self, uid):
        if not uid:
            return None
        return next((layer for layer in self.layers if layer.uid == uid), None)

    def refresh_parent_combo(self, selected_layer=None):
        layer = selected_layer or self.selected()
        if not hasattr(self, "parent_layer_combo"):
            return
        combo = self.parent_layer_combo
        combo.blockSignals(True)
        combo.clear()
        combo.addItem("Sem conexão", "")
        for candidate in self.layers:
            if layer is not None and candidate is layer:
                continue
            combo.addItem(candidate.name, candidate.uid)
        index = combo.findData(layer.parent_uid if layer else "")
        combo.setCurrentIndex(max(0, index))
        combo.blockSignals(False)

    def would_create_parent_cycle(self, layer, parent):
        current = parent
        visited = set()
        while current is not None and current.uid not in visited:
            if current is layer:
                return True
            visited.add(current.uid)
            current = self.layer_by_uid(current.parent_uid)
        return False

    def set_layer_parent(self, layer, parent, show_errors=True, preserve_scene=True):
        if parent is layer or (parent is not None and self.would_create_parent_cycle(layer, parent)):
            if show_errors:
                QMessageBox.warning(self, "Conexão inválida", "Essa conexão criaria um ciclo entre camadas.")
            self.refresh_parent_combo(layer)
            return False
        current_parent_item = layer.item.parentItem()
        desired_parent_item = parent.item if parent else None
        if current_parent_item is desired_parent_item:
            layer.parent_uid = parent.uid if parent else None
            return True

        # QGraphicsItem reparents while preserving the item's scene transform.
        # That keeps the artwork visually in place; subsequent movement becomes
        # local to its parent, so it follows the body/head while retaining its rig.
        layer.item.setParentItem(parent.item if parent else None)
        layer.parent_uid = parent.uid if parent else None
        if preserve_scene:
            # For an interactive link change, keep the artwork at the same canvas
            # coordinates while changing its coordinate system to the new parent.
            layer.base_pos = QPointF(
                layer.item.pos().x() - layer.track_dx - layer.physics_offset_x,
                layer.item.pos().y() - layer.track_dy - layer.animation_y - layer.physics_offset_y,
            )
            layer.base_rotation = layer.item.rotation() - layer.track_rotation - layer.physics_rotation
            current_scale = layer.item.scale()
            layer.base_scale = max(0.01, current_scale / max(0.01, layer.track_scale))
        # During project restore, the saved position is already parent-local.
        # Applying the layer pose below places it relative to the restored parent.
        self.refresh_parent_combo(layer)
        self.apply_layer_pose(layer)
        self.refresh_z_order()
        self.statusBar().showMessage(
            f"{layer.name}: conectado a {parent.name if parent else 'nenhuma camada'}", 2500)
        return True

    def update_layer_parent(self, *_):
        # Parent assignment is intentionally single-layer: assigning one parent
        # to several selected layers can create accidental hierarchy cycles.
        if len(self.selected_layers_for_edit()) != 1:
            return
        layer = self.selected()
        if not layer:
            return
        parent = self.layer_by_uid(self.parent_layer_combo.currentData())
        self.set_layer_parent(layer, parent)

    def apply_voice_visibility(self):
        for l in self.layers:
            target = 1.0
            if l.voice_mode == "Mostrar quando falar" and not self.speech_active:
                target = 0.0
            elif l.voice_mode == "Ocultar quando falar" and self.speech_active:
                target = 0.0
            l.voice_target_alpha = target
            if not l.visible:
                l.item.setVisible(False)
            elif l.voice_alpha > 0.001 or target > 0.001:
                l.item.setVisible(True)

    def set_speech_active(self, active):
        active = bool(active)
        if active != self.speech_active:
            self.speech_active = active
            self.apply_voice_visibility()
            self.statusBar().showMessage("Fala detectada" if active else "Fim da fala", 800)

    def apply_layer_pose(self, l):
        # Keep the squash/stretch pivot mathematically fixed in the layer's
        # local coordinates. The old mapToParent()+setPos() correction could
        # shift a compressed eye vertically, especially inside a transformed
        # parent layer. An affine translation built into the scale matrix
        # fixes the chosen pivot exactly and avoids accumulating position drift.
        desired_pos = QPointF(
            l.base_pos.x() + l.track_dx + l.physics_offset_x,
            l.base_pos.y() + l.track_dy + l.animation_y + l.physics_offset_y,
        )
        l.item.setPos(desired_pos)
        l.item.setTransformOriginPoint(l.pivot)
        l.item.setRotation(l.base_rotation + l.track_rotation + l.physics_rotation)
        l.item.setScale(max(0.01, l.base_scale * l.track_scale))

        sx = max(0.01, l.track_scale_x)
        sy = max(0.01, l.track_scale_y)
        shear_x = l.track_shear_x
        shear_y = l.track_shear_y
        px = float(l.pivot.x())
        py = float(l.pivot.y())
        # QTransform maps x'=sx*x+shear_x*y+dx and
        # y'=shear_y*x+sy*y+dy. Include the shear terms in the translation
        # so the configured pivot stays exactly fixed during the turn.
        squash_transform = QTransform(
            sx, shear_y, 0.0,
            shear_x, sy, 0.0,
            (1.0 - sx) * px - shear_x * py,
            (1.0 - sy) * py - shear_y * px, 1.0,
        )
        l.item.setTransform(squash_transform, False)

    @staticmethod
    def spring_step(position, velocity, target, stiffness, damping, dt):
        # Stable damped spring: the layer overshoots naturally and settles smoothly.
        acceleration = (target - position) * stiffness - velocity * damping
        velocity += acceleration * dt
        position += velocity * dt
        return position, velocity

    def update_layer_physics(self, layer, dt):
        mode = layer.physics_mode
        action = layer.physics_action
        intensity = layer.physics_intensity / 100.0 if mode != "Desligada" else 0.0
        strength = layer.physics_max_angle * intensity
        travel = layer.physics_max_offset * intensity
        # Webcam face position provides a lightweight estimate of head/upper-body
        # acceleration. No hair segmentation, hair landmarks or hair tracking is used.
        ax = self.clamp(self.head_acceleration_x / 7.0, -1.0, 1.0)
        ay = self.clamp(self.head_acceleration_y / 7.0, -1.0, 1.0)
        roll = self.clamp(self.head_roll / 35.0, -1.0, 1.0)
        vx = self.clamp(self.head_velocity_x / 1.5, -1.0, 1.0)
        vy = self.clamp(self.head_velocity_y / 1.5, -1.0, 1.0)

        # A squash-locked layer remains attached to its parent/base pose; its
        # own spring physics is neutralized while compressing. Parent motion
        # still moves it normally through the graphics-item hierarchy.
        squash_locked = layer.squash_lock_position and (
            "Esmagar" in layer.stretch_mode or "comprime" in layer.stretch_mode
        )
        if squash_locked:
            layer.physics_rotation = 0.0
            layer.physics_angular_velocity = 0.0
            layer.physics_offset_x = layer.physics_offset_y = 0.0
            layer.physics_velocity_x = layer.physics_velocity_y = 0.0
            return

        if action == "Automático":
            action = {
                "Cabelo": "Balanço + deslocamento",
                "Franja": "Balanço rotacional",
                "Roupa": "Atraso vertical",
                "Acessório": "Balanço + deslocamento",
                "Cauda": "Balanço + deslocamento",
                "Personalizada": "Balanço + deslocamento",
            }.get(mode, "Balanço rotacional")

        target_angle = 0.0
        target_x = 0.0
        target_y = 0.0
        if mode != "Desligada":
            if action in ("Balanço rotacional", "Balanço + deslocamento"):
                target_angle = self.clamp((-ax * 0.82 - roll * 0.28) * strength, -strength, strength)
            if action == "Atraso horizontal":
                target_x = -vx * travel
            elif action == "Atraso vertical":
                target_y = -vy * travel
            elif action == "Balanço + deslocamento":
                target_x = -vx * travel * 0.55
                target_y = -vy * travel * 0.30

        dt = max(0.001, min(0.06, dt))
        stiffness = layer.physics_stiffness
        damping = layer.physics_damping
        layer.physics_rotation, layer.physics_angular_velocity = self.spring_step(
            layer.physics_rotation, layer.physics_angular_velocity, target_angle, stiffness, damping, dt)
        layer.physics_offset_x, layer.physics_velocity_x = self.spring_step(
            layer.physics_offset_x, layer.physics_velocity_x, target_x, stiffness, damping, dt)
        layer.physics_offset_y, layer.physics_velocity_y = self.spring_step(
            layer.physics_offset_y, layer.physics_velocity_y, target_y, stiffness, damping, dt)

        # Clamp to configured physical limits, not the current intensity. This
        # lets the spring return gradually when physics is switched off or intensity is zero.
        angle_limit = max(0.0, layer.physics_max_angle)
        offset_limit = max(0.0, layer.physics_max_offset)
        if abs(layer.physics_rotation) > angle_limit:
            layer.physics_rotation = self.clamp(layer.physics_rotation, -angle_limit, angle_limit)
            layer.physics_angular_velocity *= -0.18
        if abs(layer.physics_offset_x) > offset_limit:
            layer.physics_offset_x = self.clamp(layer.physics_offset_x, -offset_limit, offset_limit)
            layer.physics_velocity_x *= -0.18
        if abs(layer.physics_offset_y) > offset_limit:
            layer.physics_offset_y = self.clamp(layer.physics_offset_y, -offset_limit, offset_limit)
            layer.physics_velocity_y *= -0.18

    def smooth_layer_tracking(self, layer, dt):
        """Ease facial targets toward their values with separate attack/return times."""
        def ease(current, target, neutral=0.0):
            returning = abs(target - neutral) < abs(current - neutral)
            tau = layer.return_smoothing if returning else layer.motion_smoothing
            if tau <= 0.0001:
                return target
            alpha = 1.0 - math.exp(-dt / tau)
            return current + (target - current) * alpha

        layer.track_dx = ease(layer.track_dx, layer.target_track_dx)
        layer.track_dy = ease(layer.track_dy, layer.target_track_dy)
        layer.track_rotation = ease(layer.track_rotation, layer.target_track_rotation)
        layer.track_scale = ease(layer.track_scale, layer.target_track_scale, 1.0)
        layer.track_scale_x = ease(layer.track_scale_x, layer.target_track_scale_x, 1.0)
        layer.track_scale_y = ease(layer.track_scale_y, layer.target_track_scale_y, 1.0)
        layer.track_shear_x = ease(layer.track_shear_x, layer.target_track_shear_x)
        layer.track_shear_y = ease(layer.track_shear_y, layer.target_track_shear_y)

    def update_animations(self):
        now = time.monotonic()
        dt = max(0.001, min(0.06, now - self.last_animation_time))
        self.last_animation_time = now
        self.animation_clock += dt
        # If the face disappears or tracking is stopped, the inertial input fades;
        # spring states then return naturally to their resting position.
        if self.last_tracking_time == 0.0 or now - self.last_tracking_time > 0.12:
            decay = math.exp(-dt * 7.0)
            self.head_velocity_x *= decay
            self.head_velocity_y *= decay
            self.head_acceleration_x *= decay
            self.head_acceleration_y *= decay
            self.head_roll *= math.exp(-dt * 4.0)
            # If the face leaves the frame, ease every expression back to neutral.
            for layer in self.layers:
                layer.target_track_dx = 0.0
                layer.target_track_dy = 0.0
                layer.target_track_rotation = 0.0
                layer.target_track_scale = 1.0
                layer.target_track_scale_x = 1.0
                layer.target_track_scale_y = 1.0
                layer.target_track_shear_x = 0.0
                layer.target_track_shear_y = 0.0
        for l in self.layers:
            self.smooth_layer_tracking(l, dt)
            if l.boil_mode != "Desligado" and l.boil_variant_items and not l.is_gif:
                # The FPS clock toggles the visibility of the original drawing
                # and the generated alternate child layers: original -> copy(s) -> loop.
                frame_total = len(l.boil_variant_items) + 1
                boil_index = int(self.animation_clock * max(1.0, l.boil_fps)) % frame_total
                if boil_index != l.boil_last_frame:
                    self.set_boil_frame(l, boil_index)
            elif not l.is_gif and l.boil_last_frame != 0:
                self.set_boil_frame(l, 0)
            if l.voice_smoothing <= 0.0001:
                l.voice_alpha = l.voice_target_alpha
            else:
                voice_alpha = 1.0 - math.exp(-dt / l.voice_smoothing)
                l.voice_alpha += (l.voice_target_alpha - l.voice_alpha) * voice_alpha
            l.item.setVisible(l.visible and l.voice_alpha > 0.001)
            l.item.setOpacity(l.opacity * l.voice_alpha)
            self.update_layer_physics(l, dt)
            mode = l.animation
            amount = l.animation_amount / 100.0
            l.animation_y = 0.0
            if "Pulinho" in mode and amount > 0:
                cycle = self.animation_clock % 2.4
                jump_duration = 0.38
                if cycle < jump_duration:
                    l.animation_y = -amount * 24.0 * math.sin(math.pi * cycle / jump_duration)
            if "claridade" in mode and amount > 0:
                pulse = 0.5 + 0.5 * math.sin(self.animation_clock * 2.0 * math.pi / 2.8)
                l.brightness_effect.setStrength(min(0.55, amount * (0.10 + 0.45 * pulse)))
            else:
                l.brightness_effect.setStrength(0.0)
            if l.squash_lock_position and ("Esmagar" in l.stretch_mode or "comprime" in l.stretch_mode):
                # The squash-only option also prevents this layer's own jump
                # animation from shifting the eye/part while it compresses.
                l.animation_y = 0.0
            self.apply_layer_pose(l)

    def update_pivot(self, *_):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        sender = self.sender()
        if sender is self.pivot_x:
            for layer in layers:
                layer.pivot = QPointF(self.pivot_x.value(), layer.pivot.y())
                layer.item.setTransformOriginPoint(layer.pivot)
                layer.pivot_handle.setPos(layer.pivot)
        elif sender is self.pivot_y:
            for layer in layers:
                layer.pivot = QPointF(layer.pivot.x(), self.pivot_y.value())
                layer.item.setTransformOriginPoint(layer.pivot)
                layer.pivot_handle.setPos(layer.pivot)

    def set_role(self, role):
        layers = self.selected_layers_for_edit()
        for layer in layers:
            layer.role = role
            # The automatic head rig uses yaw-driven perspective, not rotation
            # or screen-position movement. Users can still choose another axis.
            if (role == "Cabeça" and layer.track_signal == "Automático pela parte"
                    and not layer.head_perspective_migrated):
                layer.track_axis = "Perspectiva lateral"
                layer.head_perspective_migrated = True
        active = self.selected()
        if active is not None:
            self.track_axis.blockSignals(True)
            self.track_axis.setCurrentText(active.track_axis)
            self.track_axis.blockSignals(False)

    def layer_visibility_changed(self, item):
        row=self.layer_list.row(item)
        if 0 <= row < len(self.layers):
            self.layers[row].visible=item.checkState()==Qt.Checked
            self.apply_voice_visibility()

    def rename_layer(self):
        l=self.selected()
        if not l: return
        name, ok=QInputDialog.getText(self,"Renomear camada","Nome:",text=l.name)
        if ok and name.strip():
            l.name=name.strip(); self.layer_list.currentItem().setText(l.name)
            self.refresh_parent_combo(l)

    def remove_layer(self):
        row=self.layer_list.currentRow()
        if row<0: return
        l=self.layers[row]
        # Children become independent at their current scene position instead of
        # disappearing with their removed parent.
        for child in self.layers:
            if child.parent_uid == l.uid:
                child.item.setParentItem(None)
                child.parent_uid = None
                child.base_pos = QPointF(
                    child.item.pos().x() - child.track_dx - child.physics_offset_x,
                    child.item.pos().y() - child.track_dy - child.animation_y - child.physics_offset_y)
                child.base_rotation = child.item.rotation() - child.track_rotation - child.physics_rotation
                child.base_scale = max(0.01, child.item.scale() / max(0.01, child.track_scale))
        self.layers.pop(row)
        if l.movie: l.movie.stop()
        l.item.setParentItem(None)
        self.scene.removeItem(l.item); self.layer_list.takeItem(row)
        self.refresh_parent_combo()
        if self.layers: self.layer_list.setCurrentRow(min(row,len(self.layers)-1))

    def move_layer(self,direction):
        row=self.layer_list.currentRow(); new=row+direction
        if row<0 or not 0<=new<len(self.layers): return
        self.layers[row],self.layers[new]=self.layers[new],self.layers[row]
        it=self.layer_list.takeItem(row); self.layer_list.insertItem(new,it); self.layer_list.setCurrentRow(new)
        self.refresh_z_order()

    def reorder_from_list(self,*args):
        # Mirror visual order by stable layer UID (names need not be unique).
        by_uid = {layer.uid: layer for layer in self.layers}
        ordered = []
        for row in range(self.layer_list.count()):
            item = self.layer_list.item(row)
            layer = by_uid.get(item.data(Qt.UserRole))
            if layer is not None:
                ordered.append(layer)
        if len(ordered) == len(self.layers):
            self.layers = ordered
            self.refresh_z_order()
            self.refresh_parent_combo()

    def refresh_z_order(self):
        for z,l in enumerate(self.layers): l.item.setZValue(z)

    def nudge_selected(self,dx,dy):
        layers = self.selected_layers_for_edit()
        if not layers:
            return
        for layer in self.selected_transform_roots(layers):
            layer.base_pos = layer.base_pos + QPointF(dx, dy)
            self.apply_layer_pose(layer)
        active = self.selected()
        if active is not None:
            self.set_controls(self.x, active.base_pos.x())
            self.set_controls(self.y, active.base_pos.y())
            self._last_transform_control_x = active.base_pos.x()
            self._last_transform_control_y = active.base_pos.y()

    @staticmethod
    def clamp(v,lo,hi): return max(lo,min(hi,v))

    def apply_tracking(self,cx,cy,roll,eye_open,mouth_open,brow_raise,
                       gaze_left=0.0,gaze_right=0.0,left_open=1.0,right_open=1.0,
                       gaze_left_y=0.0,gaze_right_y=0.0,head_yaw=0.0):
        # Estimate movement from face-center changes. This drives secondary-motion
        # physics for hair/cloth/accessories without attempting to detect those parts.
        now = time.monotonic()
        dx = (cx - 0.5) * 2.0
        dy = (cy - 0.5) * 2.0
        if self.last_tracking_sample is not None:
            prev_x, prev_y, prev_roll = self.last_tracking_sample
            dt = max(0.015, min(0.15, now - self.last_tracking_time))
            raw_vx = self.clamp((dx - prev_x) / dt, -5.0, 5.0)
            raw_vy = self.clamp((dy - prev_y) / dt, -5.0, 5.0)
            old_vx, old_vy = self.head_velocity_x, self.head_velocity_y
            # Landmark noise can create fake velocity/acceleration. A small
            # dead-zone plus slower low-pass filtering keeps hair/cloth physics
            # from buzzing while the user holds still.
            if abs(raw_vx) < 0.10: raw_vx = 0.0
            if abs(raw_vy) < 0.10: raw_vy = 0.0
            velocity_alpha = min(1.0, dt * 8.0)
            self.head_velocity_x += (raw_vx - self.head_velocity_x) * velocity_alpha
            self.head_velocity_y += (raw_vy - self.head_velocity_y) * velocity_alpha
            raw_ax = self.clamp((self.head_velocity_x - old_vx) / dt, -20.0, 20.0)
            raw_ay = self.clamp((self.head_velocity_y - old_vy) / dt, -20.0, 20.0)
            if abs(raw_ax) < 1.0: raw_ax = 0.0
            if abs(raw_ay) < 1.0: raw_ay = 0.0
            accel_alpha = min(1.0, dt * 5.0)
            self.head_acceleration_x += (raw_ax - self.head_acceleration_x) * accel_alpha
            self.head_acceleration_y += (raw_ay - self.head_acceleration_y) * accel_alpha
            target_roll = self.clamp(roll, -45.0, 45.0)
            roll_alpha = 1.0 - math.exp(-dt / 0.10)
            self.head_roll += (target_roll - self.head_roll) * roll_alpha
        else:
            self.head_velocity_x = self.head_velocity_y = 0.0
            self.head_acceleration_x = self.head_acceleration_y = 0.0
            self.head_roll = self.clamp(roll, -45.0, 45.0)
        self.last_tracking_sample = (dx, dy, roll)
        self.last_tracking_time = now

        # Every layer can be driven by any facial signal and mapped to position,
        # rotation or scale. This avoids forcing mouth/eyes to squash to animate.
        dx=(cx-.5)*2.0; dy=(cy-.5)*2.0
        signals={
            "Olhar esquerdo X":gaze_left, "Olhar esquerdo Y":gaze_left_y,
            "Olhar direito X":gaze_right, "Olhar direito Y":gaze_right_y,
            "Olho esquerdo abrir/fechar":1.0-left_open,
            "Olho direito abrir/fechar":1.0-right_open,
            "Ambos olhos abrir/fechar":1.0-eye_open,
            "Boca abrir/fechar":mouth_open,
            "Sobrancelha subir/descer":brow_raise,
            "Cabeça esquerda/direita":dx,
            "Cabeça cima/baixo":dy,
            "Inclinação da cabeça":max(-1.0,min(1.0,roll/35.0)),
            "Virar cabeça esquerda/direita":self.clamp(head_yaw, -1.0, 1.0),
        }
        paired_gaze = {
            "Olhar esquerdo X + Y": (gaze_left, gaze_left_y),
            "Olhar direito X + Y": (gaze_right, gaze_right_y),
            "Olhar ambos X + Y": ((gaze_left + gaze_right) / 2.0,
                                  (gaze_left_y + gaze_right_y) / 2.0),
        }
        for l in self.layers:
            signal=l.track_signal
            if signal=="Automático pela parte":
                if l.role=="Cabeça": signal="Virar cabeça esquerda/direita"
                elif l.role=="Olho esquerdo": signal="Olho esquerdo abrir/fechar"
                elif l.role=="Olho direito": signal="Olho direito abrir/fechar"
                elif l.role=="Ambos os olhos": signal="Ambos olhos abrir/fechar"
                elif l.role=="Boca": signal="Boca abrir/fechar"
                elif l.role in ("Sobrancelha esquerda","Sobrancelha direita","Ambas as sobrancelhas"): signal="Sobrancelha subir/descer"
                else: signal="Cabeça esquerda/direita"

            stability = self.clamp(l.tracking_stability / 100.0, 0.0, 1.0)
            deadband = 0.003 + 0.022 * stability
            filter_tau = 0.025 + 0.125 * stability
            if signal in ("Olhar esquerdo X + Y", "Olhar direito X + Y", "Olhar ambos X + Y"):
                previous_filter_time = l.filtered_tracking_pair_time
            else:
                previous_filter_time = l.filtered_tracking_signal_time
            filter_dt = max(0.015, min(0.15, now - previous_filter_time)) if previous_filter_time else 0.033
            filter_alpha = 1.0 - math.exp(-filter_dt / filter_tau)

            def filter_component(current, target):
                delta = target - current
                if abs(delta) <= deadband:
                    filtered_target = current
                else:
                    filtered_target = current + math.copysign(abs(delta) - deadband, delta)
                return current + (filtered_target - current) * filter_alpha

            is_paired_gaze = signal in paired_gaze
            if is_paired_gaze:
                raw_x, raw_y = paired_gaze[signal]
                raw_x *= l.sensitivity
                raw_y *= l.sensitivity
                if (l.filtered_tracking_pair is None or l.filtered_tracking_pair_name != signal
                        or l.filtered_tracking_signal_name != signal):
                    l.filtered_tracking_pair = (raw_x, raw_y)
                    l.filtered_tracking_pair_name = signal
                else:
                    old_x, old_y = l.filtered_tracking_pair
                    l.filtered_tracking_pair = (
                        filter_component(old_x, raw_x),
                        filter_component(old_y, raw_y),
                    )
                value_x, value_y = l.filtered_tracking_pair
                l.filtered_tracking_signal_name = signal
                l.filtered_tracking_signal_time = now
                l.filtered_tracking_pair_time = now
            else:
                raw_value = signals.get(signal, 0.0) * l.sensitivity
                if l.filtered_tracking_signal is None or l.filtered_tracking_signal_name != signal:
                    l.filtered_tracking_signal = raw_value
                    l.filtered_tracking_signal_name = signal
                else:
                    l.filtered_tracking_signal = filter_component(l.filtered_tracking_signal, raw_value)
                l.filtered_tracking_signal_time = now
                value = l.filtered_tracking_signal

            lo,hi=l.signal_min,l.signal_max
            positive_signals = {
                "Olho esquerdo abrir/fechar", "Olho direito abrir/fechar",
                "Ambos olhos abrir/fechar", "Boca abrir/fechar",
                "Sobrancelha subir/descer"
            }
            if signal in positive_signals and lo == -1.0 and hi == 1.0:
                lo,hi = 0.0,1.0

            def map_to_output(input_value):
                t = 0.0 if abs(hi-lo) < 1e-9 else max(0.0, min(1.0, (input_value-lo)/(hi-lo)))
                return l.output_min + (l.output_max-l.output_min) * t

            def map_gaze_axis(input_value, distance):
                # Gaze values are centered at zero. The horizontal/vertical
                # movement controls independently define their maximum travel.
                t = 0.5 if abs(hi-lo) < 1e-9 else self.clamp((input_value-lo)/(hi-lo), 0.0, 1.0)
                return (t * 2.0 - 1.0) * max(0.0, float(distance))

            if is_paired_gaze:
                output_x = map_gaze_axis(value_x, l.move_x)
                output_y = map_gaze_axis(value_y, l.move_y)
                output = output_x
                t = 0.5 * (self.clamp((value_x-lo)/(hi-lo) if abs(hi-lo)>1e-9 else 0.5, 0.0, 1.0) +
                           self.clamp((value_y-lo)/(hi-lo) if abs(hi-lo)>1e-9 else 0.5, 0.0, 1.0))
            else:
                t=0.0 if abs(hi-lo)<1e-9 else max(0.0,min(1.0,(value-lo)/(hi-lo)))
                output=l.output_min+(l.output_max-l.output_min)*t
                output_x = output_y = output

            l.target_track_dx = 0.0; l.target_track_dy = 0.0
            l.target_track_rotation = 0.0; l.target_track_scale = 1.0
            l.target_track_scale_x = 1.0; l.target_track_scale_y = 1.0
            l.target_track_shear_x = 0.0
            l.target_track_shear_y = 0.0

            squash_only = l.squash_lock_position and (
                "Esmagar" in l.stretch_mode or "comprime" in l.stretch_mode
            )
            if not squash_only:
                if l.track_axis == "Posição X + Y":
                    if is_paired_gaze:
                        l.target_track_dx = self.clamp(output_x, l.min_x, l.max_x)
                        l.target_track_dy = self.clamp(output_y, l.min_y, l.max_y)
                    else:
                        l.target_track_dx = self.clamp(output, l.min_x, l.max_x)
                        l.target_track_dy = self.clamp(output, l.min_y, l.max_y)
                elif l.track_axis=="Posição X":
                    axis_output = output_x if is_paired_gaze else output
                    l.target_track_dx = self.clamp(axis_output, l.min_x, l.max_x)
                elif l.track_axis=="Posição Y":
                    axis_output = output_y if is_paired_gaze else output
                    l.target_track_dy = self.clamp(axis_output, l.min_y, l.max_y)
                elif l.track_axis=="Rotação":
                    l.target_track_rotation = output
                elif l.track_axis=="Escala":
                    l.target_track_scale = max(.01, 1.0 + output/100.0)
                elif l.track_axis=="Perspectiva lateral":
                    # Legacy horizontal perspective mode for older projects.
                    output_center = (l.output_min + l.output_max) * 0.5
                    output_radius = max(1.0, abs(l.output_max-output_center),
                                        abs(output_center-l.output_min))
                    # The camera frame is mirrored; keep the avatar turn on the
                    # same side as the head movement signal.
                    turn = self.clamp((output-output_center) / output_radius, -1.0, 1.0)
                    turn_strength = abs(turn)
                    perspective = self.clamp(l.head_perspective_amount / 100.0, 0.0, 3.0)
                    l.target_track_scale_x = max(0.18, 1.0 - turn_strength * 0.36 * perspective)
                    l.target_track_scale_y = 1.0 + turn_strength * 0.055 * perspective
                    l.target_track_shear_x = turn * 0.055 * perspective
                    l.target_track_shear_y = turn * 0.18 * perspective
                elif l.track_axis=="Perspectiva pelo osso":
                    output_center = (l.output_min + l.output_max) * 0.5
                    output_radius = max(1.0, abs(l.output_max-output_center),
                                        abs(output_center-l.output_min))
                    raw_turn = self.clamp((output-output_center) / output_radius, -1.0, 1.0)
                    bone_dx = l.bone_tip.x() - l.bone_root.x()
                    bone_dy = l.bone_tip.y() - l.bone_root.y()
                    bone_length = math.hypot(bone_dx, bone_dy)
                    if bone_length < 1e-4:
                        bone_dx, bone_dy, bone_length = 1.0, 0.0, 1.0
                    ux, uy = bone_dx / bone_length, bone_dy / bone_length
                    side_sign = 1.0 if bone_dx >= 0.0 else -1.0
                    # Match the mirrored webcam's left/right direction to the avatar.
                    turn = raw_turn * side_sign
                    turn_strength = abs(turn)
                    perspective = self.clamp(l.head_perspective_amount / 100.0, 0.0, 3.0)
                    along = max(0.18, 1.0 - turn_strength * 0.36 * perspective)
                    across = 1.0 + turn_strength * 0.055 * perspective
                    cross = (along - across) * ux * uy
                    # Rotate the squash axis to match the editable bone direction.
                    l.target_track_scale_x = along * ux * ux + across * uy * uy
                    l.target_track_scale_y = along * uy * uy + across * ux * ux
                    l.target_track_shear_x = cross + turn * 0.055 * perspective * uy
                    l.target_track_shear_y = cross + turn * 0.18 * perspective * ux
                elif l.track_axis=="Movimento pelo osso" and l.bone_enabled:
                    bone_dx = l.bone_tip.x() - l.bone_root.x()
                    bone_dy = l.bone_tip.y() - l.bone_root.y()
                    bone_length = math.hypot(bone_dx, bone_dy)
                    if bone_length > 1e-4:
                        positive_signal = signal in {
                            "Boca abrir/fechar", "Sobrancelha subir/descer"
                        }
                        drive = t if positive_signal else self.clamp(
                            (output - (l.output_min + l.output_max) * 0.5) /
                            max(1.0, abs(l.output_max-l.output_min) * 0.5), -1.0, 1.0
                        )
                        travel = max(l.move_x, l.move_y)
                        l.target_track_dx = (bone_dx / bone_length) * drive * travel
                        l.target_track_dy = (bone_dy / bone_length) * drive * travel

            # Stretch/squash is independent from the positional/scale output.
            # Eye signals above are already canonical closure values: 0 = open,
            # 1 = closed. Older projects may have their generic input range
            # reversed from previous tuning; do not let that reverse eye squash.
            # Keep the configured sensitivity, but derive eye deformation from
            # the actual closure amount so closing always compresses in squash mode.
            eye_closure_signals = {
                "Olho esquerdo abrir/fechar",
                "Olho direito abrir/fechar",
                "Ambos olhos abrir/fechar",
            }
            deform_t = self.clamp(value, 0.0, 1.0) if signal in eye_closure_signals else t
            stretch = (l.stretch_amount / 100.0) * deform_t
            if l.stretch_mode == "Esticar horizontal (X)":
                l.target_track_scale_x = 1.0 + stretch
            elif l.stretch_mode == "Esticar vertical (Y)":
                l.target_track_scale_y = 1.0 + stretch
            elif l.stretch_mode == "Elástico horizontal (X aumenta / Y comprime)":
                factor = 1.0 + stretch
                l.target_track_scale_x = factor
                l.target_track_scale_y = 1.0 / factor
            elif l.stretch_mode == "Elástico vertical (Y aumenta / X comprime)":
                factor = 1.0 + stretch
                l.target_track_scale_y = factor
                l.target_track_scale_x = 1.0 / factor
            elif l.stretch_mode == "Esmagar horizontal (X diminui)":
                l.target_track_scale_x = max(0.05, 1.0 - min(0.95, stretch))
            elif l.stretch_mode == "Esmagar vertical (Y diminui)":
                l.target_track_scale_y = max(0.05, 1.0 - min(0.95, stretch))
            elif l.stretch_mode == "Elástico inverso horizontal (X comprime / Y aumenta)":
                factor = max(0.05, 1.0 - min(0.95, stretch))
                l.target_track_scale_x = factor
                l.target_track_scale_y = 1.0 + stretch
            elif l.stretch_mode == "Elástico inverso vertical (Y comprime / X aumenta)":
                factor = max(0.05, 1.0 - min(0.95, stretch))
                l.target_track_scale_y = factor
                l.target_track_scale_x = 1.0 + stretch

    def reset_tracking_pose(self):
        self.last_tracking_sample = None
        self.last_tracking_time = 0.0
        self.head_velocity_x = self.head_velocity_y = 0.0
        self.head_acceleration_x = self.head_acceleration_y = 0.0
        self.head_roll = 0.0
        for l in self.layers:
            l.target_track_dx = 0.0; l.target_track_dy = 0.0
            l.target_track_rotation = 0.0; l.target_track_scale = 1.0
            l.target_track_scale_x = 1.0; l.target_track_scale_y = 1.0
            l.target_track_shear_x = 0.0; l.target_track_shear_y = 0.0
            l.filtered_tracking_signal = None
            l.filtered_tracking_signal_name = None
            l.filtered_tracking_signal_time = 0.0
            l.filtered_tracking_pair = None
            l.filtered_tracking_pair_name = None
            l.filtered_tracking_pair_time = 0.0

    def project_data(self):
        data=[]
        for l in self.layers:
            data.append({"path":l.path,"layer_id":l.uid,"parent_layer_id":l.parent_uid,
                "name":l.name,"role":l.role,"x":l.base_pos.x(),"y":l.base_pos.y(),
                "scale":l.base_scale,"rotation":l.base_rotation,"opacity":l.opacity,"visible":l.visible,
                "sensitivity":l.sensitivity,"move_x":l.move_x,"move_y":l.move_y,"open_amount":l.open_amount,
                "close_amount":l.close_amount,"min_x":l.min_x,"max_x":l.max_x,"min_y":l.min_y,"max_y":l.max_y,
                "pivot_x":l.pivot.x(),"pivot_y":l.pivot.y(),"track_signal":l.track_signal,
                "track_axis":l.track_axis,"signal_min":l.signal_min,"signal_max":l.signal_max,
                "output_min":l.output_min,"output_max":l.output_max,"voice_mode":l.voice_mode,
                "voice_smoothing":l.voice_smoothing,
                "animation":l.animation,"animation_amount":l.animation_amount,
                "boil_mode":l.boil_mode,"boil_frame_count":l.boil_frame_count,
                "boil_intensity":l.boil_intensity,"boil_fps":l.boil_fps,
                "copy_edge_variation":l.copy_edge_variation,
                "copy_edge_intensity":l.copy_edge_intensity,
                "copy_edge_seed":l.copy_edge_seed,
                "stretch_mode":l.stretch_mode,"stretch_amount":l.stretch_amount,
                "squash_lock_position":l.squash_lock_position,
                "tracking_stability":l.tracking_stability,
                "motion_smoothing":l.motion_smoothing,"return_smoothing":l.return_smoothing,
                "physics_mode":l.physics_mode,"physics_action":l.physics_action,
                "physics_intensity":l.physics_intensity,"physics_stiffness":l.physics_stiffness,
                "physics_damping":l.physics_damping,"physics_max_angle":l.physics_max_angle,
                "physics_max_offset":l.physics_max_offset,
                "head_perspective_migrated":l.head_perspective_migrated,
                "head_perspective_amount":l.head_perspective_amount,
                "bone_enabled":l.bone_enabled,
                "bone_root_x":l.bone_root.x(),"bone_root_y":l.bone_root.y(),
                "bone_tip_x":l.bone_tip.x(),"bone_tip_y":l.bone_tip.y()})
        return {"format":12,"background":self.background_mode.currentText(),"layers":data}

    def save_project(self):
        if not self.project_path: return self.save_project_as()
        try:
            Path(self.project_path).write_text(json.dumps(self.project_data(),indent=2),encoding="utf-8")
            self.statusBar().showMessage("Projeto salvo.",3000)
        except Exception as e: QMessageBox.critical(self,"Erro ao salvar",str(e))

    def save_project_as(self):
        path,_=QFileDialog.getSaveFileName(self,"Salvar projeto","avatar.vtl","VTube Layers (*.vtl)")
        if path:
            if not path.endswith(".vtl"): path+=".vtl"
            self.project_path=path; self.save_project()

    def open_project(self):
        path,_=QFileDialog.getOpenFileName(self,"Abrir projeto","","VTube Layers (*.vtl *.json)")
        if not path: return
        try:
            data=json.loads(Path(path).read_text(encoding="utf-8")); self.new_project(); self.project_path=path
            self.background_mode.setCurrentText(data.get("background", "Verde chroma"))
            entries = data.get("layers", [])
            for entry in entries:
                if Path(entry["path"]).exists(): self.add_layer(entry["path"],entry)
                else: QMessageBox.warning(self,"Arquivo ausente",f"Não encontrado:\n{entry['path']}")
            # Restore hierarchy only after every layer has been created. Parent
            # links are applied recursively so a child is attached after its own
            # parent, and saved positions are interpreted in parent-local space.
            restored = set()
            restoring = set()
            def restore_parent(uid):
                if uid in restored or uid in restoring:
                    return
                child = self.layer_by_uid(uid)
                if child is None:
                    return
                restoring.add(uid)
                parent = self.layer_by_uid(child.parent_uid)
                if parent is not None:
                    restore_parent(parent.uid)
                    if parent.uid not in restoring:
                        self.set_layer_parent(child, parent, show_errors=False, preserve_scene=False)
                    else:
                        child.parent_uid = None
                elif child.parent_uid:
                    child.parent_uid = None
                restoring.discard(uid)
                restored.add(uid)
            for layer in list(self.layers):
                restore_parent(layer.uid)
            self.refresh_parent_combo(self.selected())
            self.statusBar().showMessage(f"Projeto aberto: {path}",4000)
        except Exception as e: QMessageBox.critical(self,"Erro ao abrir projeto",str(e))

    def new_project(self):
        # Detach first so removing a parent cannot implicitly remove its children.
        for l in self.layers:
            l.item.setParentItem(None)
        for l in self.layers:
            if l.movie: l.movie.stop()
            self.scene.removeItem(l.item)
        self.layers.clear(); self.layer_list.clear(); self.project_path=None
        self.apply_voice_visibility()

    def fit_view(self):
        rect=self.scene.itemsBoundingRect().adjusted(-50,-50,50,50) if self.layers else self.scene.sceneRect()
        self.view.fitInView(rect,Qt.KeepAspectRatio)

    def closeEvent(self,event):
        if self.camera_panel.is_running(): self.camera_panel.toggle()
        if self.voice_panel.stream is not None: self.voice_panel.toggle()
        self.animation_timer.stop()
        for l in self.layers:
            if l.movie: l.movie.stop()
        super().closeEvent(event)


def main():
    app=QApplication(sys.argv); app.setApplicationName("VTube Layers")
    window=MainWindow(); window.show(); window.fit_view(); sys.exit(app.exec())

if __name__=="__main__": main()
